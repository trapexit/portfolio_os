/*****

$Id: KeyboardDriver.c,v 1.1 1993/06/14 21:17:44 dplatt Exp $

$Log: KeyboardDriver.c,v $
 * Revision 1.1  1993/06/14  21:17:44  dplatt
 * Dragon beta
 *

*****/

/*
  Copyright The 3DO Company Inc., 1993
  All Rights Reserved Worldwide.
  Company confidential and proprietary.
  Contains unpublished technical data.
*/

/*
  KeyboardDriver.c - Control Port driverlet code for 3DO keyboards.

*/

#include "types.h"
#include "item.h"
#include "kernel.h"
#include "mem.h"
#include "nodes.h"
#include "debug.h"
#include "list.h"
#include "device.h"
#include "driver.h"
#include "kernel.h"
#include "kernelnodes.h"
#include "io.h"
#include "operror.h"

#include "event.h"
#include "hardware.h" 
#include "controlport.h"

#include "event.h"
#include "poddriver.h"

#ifdef ARMC
#include "stdio.h"
#else
#include <stdlib.h>
#endif

extern int32 debugFlag;

/* #define DEBUG */

#ifdef DEBUG
# define DBUG(x)  printf x
#else
# define DBUG(x) /* x */
#endif

#ifdef DEBUG2
# define DBUG2(x)  printf x
#else
# define DBUG2(x) /* x */
#endif

#define DBUG0(x) if (debugFlag) { printf x ; }

#include "strings.h"

/*
  3DO keyboard driverlet.

  Private data assignments:
    [0] KB_COMMANDOUT  -- command byte to be sent
    [1] KB_DATAOUT     -- data byte(s) to be sent or echoed
    [2] KB_PHASE       -- handshake / startup phase
    [3] KB_KEYMATRIX   -- pointer to 2 x 32-byte key matrices:
                         first 32 bytes = current, next 32 = previous
                         (256 bits each, one bit per scancode)
    [4] KB_LEDBITS     -- LED bits to be sent (NumLock / CapsLock /
                         ScrollLock per KEYBOARD_LED_* in event.h)
    [5] KB_SENDLEDS    -- nonzero if LED bits need to be sent out
    [6] KB_PARSESTATE  -- byte stream parser state (PS/2 prefixes,
                         see PARSE_* below)
    [7] KB_EVENTS_RDY  -- EVENTBIT0_Keyboard* bits accumulated for
                         next PD_AppendEventFrames pass

  The host commands and status codes below match the IBM PS/2
  keyboard protocol. 3DO never released a keyboard, but every
  symbol in the (otherwise-stub) original driverlet (0xED set-LEDs,
  0xF4 enable, 0xF5 disable, 0xFF reset, 0xAA init-OK, 0xF0 key-up
  prefix, 0xFE resend, 0xFD failure) lines up exactly with PS/2
  Scan Code Set 2 -- which is what we implement here.

  Wire format on PBUS per portfolio_os/src/input/EventBroker.c
  BitTable[24]: 24 bits in / 16 bits out per field. We treat the
  byte 0 of the input (after the device-ID strip) as the next
  scancode byte, exactly as a PS/2 keyboard would deliver it.
  base[0] is the device-class byte (0x02 or 0x4B); base[1] is the
  freshest scancode byte; we only consume new bytes when they
  differ from the previous frame's value (0x00 = no key in
  flight).
*/

#define KB_COMMANDOUT  0
#define KB_DATAOUT     1
#define KB_PHASE       2
#define KB_KEYMATRIX   3
#define KB_LEDBITS     4
#define KB_SENDLEDS    5
#define KB_PARSESTATE  6
#define KB_EVENTS_RDY  7
#define KB_PAUSE_TIMER 8   /* frames left to hold synthetic Pause press */
#define KB_CAPS_STATE  9   /* persistent caps-lock toggle */
#define KB_CHAR_LATCH 10   /* latched CharacterEventData for the next emit */
#define KB_CHAR_MODS  11
/* Synthetic scancode for the Pause/Break key. Pause is the ONLY PS/2
 * Set 2 key that uses the E1 multibyte prefix instead of a single
 * scancode, so it has no natural matrix bit. We pick 0x84 -- not used
 * by any standard PS/2 Set 2 key -- and pulse it for a few frames
 * when the full E1 14 77 E1 F0 14 F0 77 sequence completes. */
#define KB_SC_PAUSE    0x84
#define KB_PAUSE_HOLD_FRAMES 2
/* Byte 1 of the keyboard's PBUS frame is the current scancode byte.
   When no scancode is in flight, the keyboard transmits 0x00. */
#define KB_LASTBYTE_OFFSET   1

/* Parser state -- the lower nibble holds flag bits. */
#define PARSE_RELEASE   0x01u   /* next byte is a release scancode */
#define PARSE_EXTENDED  0x02u   /* next byte is an E0-prefixed key */
#define PARSE_E1        0x04u   /* inside an E1 (Pause/Break) sequence */
/* Lower nibble of the upper byte counts how many more bytes of the
 * E1 sequence we still need to swallow. E1 starts the count at 7. */
#define PARSE_E1_COUNT_MASK  0xF0u
#define PARSE_E1_COUNT_SHIFT 4
/* Upper byte caches the last consumed scancode-byte so we ignore
   stale repeats (the keyboard transmits the same byte until a new
   one is available). */
#define PARSE_LASTBYTE_MASK  0xFF00u
#define PARSE_LASTBYTE_SHIFT 8

#define KBCMD_HANDSHAKE 0x00
#define KBCMD_STATUS    0xED
#define KBCMD_ENABLE    0xF4
#define KBCMD_DISABLE   0xF5
#define KBCMD_RESENT    0xF6
#define KBCMD_RESET     0xFF

#define KBSTAT_OVERRUN  0x00
#define KBSTAT_INITOK   0xAA
#define KBSTAT_KEYUP    0xF0
#define KBSTAT_FAILURE  0xFD
#define KBSTAT_RESEND   0xFE

#define KBSCAN_EXTPREFIX   0xE0  /* PS/2 extended-key prefix */
#define KBSCAN_PAUSE_PREFIX 0xE1  /* PS/2 Pause/Break key prefix */

/* PS/2 Set 2 -> ASCII decode tables. Both 128 entries, indexed by
 * the base (non-E0) scancode. Bytes left at 0 are non-printing keys
 * (modifiers, function keys, dead lookups) and don't emit a
 * CharacterEntered event. */
static const uint8 PS2_SC_TO_ASCII[128] = {
  /* 0x00 */ 0,0,0,0,0,0,0,0,  0,0,0,0,0,0,'`',0,
  /* 0x10 */ 0,0,0,0,0,'q','1',0,  0,0,'z','s','a','w','2',0,
  /* 0x20 */ 0,'c','x','d','e','4','3',0,  0,' ','v','f','t','r','5',0,
  /* 0x30 */ 0,'n','b','h','g','y','6',0,  0,0,'m','j','u','7','8',0,
  /* 0x40 */ 0,',','k','i','o','0','9',0,  0,'.','/','l',';','p','-',0,
  /* 0x50 */ 0,0,'\'',0,'[','=',0,0,        0,0,'\n',']',0,'\\',0,0,
  /* 0x60 */ 0,0,0,0,0,0,'\b',0,            0,0,0,0,0,0,0,0,
  /* 0x70 */ 0,0,0,0,0,0,0x1B,0,            0,0,0,0,0,0,0,0
};

static const uint8 PS2_SC_TO_ASCII_SHIFTED[128] = {
  /* 0x00 */ 0,0,0,0,0,0,0,0,  0,0,0,0,0,0,'~',0,
  /* 0x10 */ 0,0,0,0,0,'Q','!',0,  0,0,'Z','S','A','W','@',0,
  /* 0x20 */ 0,'C','X','D','E','$','#',0,  0,' ','V','F','T','R','%',0,
  /* 0x30 */ 0,'N','B','H','G','Y','^',0,  0,0,'M','J','U','&','*',0,
  /* 0x40 */ 0,'<','K','I','O',')','(',0,  0,'>','?','L',':','P','_',0,
  /* 0x50 */ 0,0,'"',0,'{','+',0,0,         0,0,'\n','}',0,'|',0,0,
  /* 0x60 */ 0,0,0,0,0,0,'\b',0,            0,0,0,0,0,0,0,0,
  /* 0x70 */ 0,0,0,0,0,0,0x1B,0,            0,0,0,0,0,0,0,0
};

/* Modifier scancodes (base / E0-extended share the same key role). */
#define KBSC_LSHIFT 0x12
#define KBSC_RSHIFT 0x59
#define KBSC_LCTRL  0x14
#define KBSC_LALT   0x11
#define KBSC_CAPS   0x58

static void StampFrame(EventFrame *thisFrame, Pod *thisPod) {
  thisFrame->ef_PodNumber = thisPod->pod_Number;
  thisFrame->ef_PodPosition = thisPod->pod_Position;
  thisFrame->ef_GenericPosition =
    thisPod->pod_GenericNumber[GENERIC_Keyboard];
  DBUG0(("Stamped event pod %d position %d generic %d\n",thisFrame->ef_PodNumber, thisFrame->ef_PodPosition, thisFrame->ef_GenericPosition));
}

Err KeyboardDriver(PodInterface *interfaceStruct)
{
  Pod *pod;
  uint32 events, dataOut;
  uint8 *base;
  EventFrame *thisFrame;
  uint32 *matrix;          /* points at the current 32-byte matrix */
  uint32 parseState;
  uint8 inByte, lastByte, scanCode;
  KeyboardEventData *ked;

  pod = interfaceStruct->pi_Pod;
  DBUG(("Keyboard driver, function %d\n", interfaceStruct->pi_Command));

  switch (interfaceStruct->pi_Command) {
  case PD_InitDriver:
    DBUG0(("Keyboard driverlet init\n"));
    break;

  case PD_InitPod:
    DBUG0(("Keyboard pod init\n"));
    memset(pod->pod_PrivateData, 0, sizeof pod->pod_PrivateData);
    /* Allocate 64 bytes: first 32 = current key matrix, next 32 =
       previous-frame snapshot. We compare them at PD_AppendEventFrames
       time to spot per-key transitions. */
    pod->pod_PrivateData[KB_KEYMATRIX] = (uint32) malloc(64);
    if (!pod->pod_PrivateData[KB_KEYMATRIX]) {
      return MakeKErr(ER_SEVER,ER_C_STND,ER_NoMem);
    }
    memset((void *) pod->pod_PrivateData[KB_KEYMATRIX], 0, 64);
    pod->pod_PrivateData[KB_SENDLEDS] = TRUE;
    pod->pod_PrivateData[KB_PARSESTATE] = 0;
    pod->pod_PrivateData[KB_EVENTS_RDY] = 0;
    pod->pod_Flags = POD_IsKeyboard;
    break;

  case PD_ParsePodInput:
    DBUG(("Keyboard parse data\n"));
    base = interfaceStruct->pi_ControlPortBuffers->
        mb_Segment[MB_INPUT_SEGMENT].bs_SegmentBase + pod->pod_InputByteOffset;

    matrix     = (uint32 *) pod->pod_PrivateData[KB_KEYMATRIX];
    parseState = pod->pod_PrivateData[KB_PARSESTATE];
    lastByte   = (uint8)((parseState & PARSE_LASTBYTE_MASK) >> PARSE_LASTBYTE_SHIFT);
    inByte     = base[KB_LASTBYTE_OFFSET];

    events = EVENTBIT0_KeyboardDataArrived;  /* heartbeat, every frame */

    /* Pause-pulse countdown. When set, decrement; clear synthetic
     * Pause bit when timer expires so the user-side sees a clean
     * press -> release transition. Runs every parse tick, regardless
     * of new wire data. */
    {
      uint32 ptimer = pod->pod_PrivateData[KB_PAUSE_TIMER];
      if (ptimer > 0) {
        ptimer--;
        if (ptimer == 0) {
          int idx  = KB_SC_PAUSE >> 5;
          uint32 m = 1u << (KB_SC_PAUSE & 0x1F);
          matrix[idx] &= ~m;
          events |= EVENTBIT0_KeyboardKeyReleased
                  | EVENTBIT0_KeyboardUpdate;
        }
        pod->pod_PrivateData[KB_PAUSE_TIMER] = ptimer;
      }
    }

    /* Only act on a NEW byte. The keyboard repeats its most-recent
       byte until a new event arrives. */
    if (inByte != 0 && inByte != lastByte) {
      /* PS/2 E1 (Pause/Break) prefix sequence:
       *   make:  E1 14 77 E1 F0 14 F0 77    (8 bytes, no break code)
       * Once we see E1 we swallow the next 7 bytes wholesale and pulse
       * a synthetic Pause scancode (KB_SC_PAUSE = 0x84). Skips the
       * normal parser dispatch so the embedded 14 / 77 / F0 don't
       * pollute the key matrix. */
      if (parseState & PARSE_E1) {
        uint8 cnt = (uint8)((parseState & PARSE_E1_COUNT_MASK)
                            >> PARSE_E1_COUNT_SHIFT);
        if (cnt > 0) {
          cnt--;
          parseState = (parseState & ~PARSE_E1_COUNT_MASK)
                     | ((uint32)cnt << PARSE_E1_COUNT_SHIFT);
        }
        if (cnt == 0) {
          /* Sequence complete. Fire synthetic Pause press, start the
           * release-timer that auto-clears the bit. */
          int idx  = KB_SC_PAUSE >> 5;
          uint32 m = 1u << (KB_SC_PAUSE & 0x1F);
          matrix[idx] |= m;
          events |= EVENTBIT0_KeyboardKeyPressed
                  | EVENTBIT0_KeyboardUpdate;
          pod->pod_PrivateData[KB_PAUSE_TIMER] = KB_PAUSE_HOLD_FRAMES;
          parseState &= ~PARSE_E1;
        }
        /* Stash the consumed byte as last-byte and skip the normal
         * dispatch. */
        goto stash_last_byte;
      }
      switch (inByte) {
      case KBSTAT_INITOK:
        /* Handshake reply. Clear matrix, reset parser. */
        memset(matrix, 0, 32);
        parseState &= ~(PARSE_RELEASE | PARSE_EXTENDED | PARSE_E1
                       | PARSE_E1_COUNT_MASK);
        events |= EVENTBIT0_KeyboardUpdate;
        break;
      case KBSCAN_EXTPREFIX:
        parseState |= PARSE_EXTENDED;
        break;
      case KBSCAN_PAUSE_PREFIX:
        /* Enter Pause sequence: 7 more bytes to consume. */
        parseState |= PARSE_E1;
        parseState = (parseState & ~PARSE_E1_COUNT_MASK)
                   | ((uint32)7u << PARSE_E1_COUNT_SHIFT);
        break;
      case KBSTAT_KEYUP:
        parseState |= PARSE_RELEASE;
        break;
      case KBSTAT_FAILURE:
      case KBSTAT_RESEND:
      case KBSTAT_OVERRUN:
        /* Error byte -- drop in-progress key state. */
        parseState &= ~(PARSE_RELEASE | PARSE_EXTENDED | PARSE_E1
                       | PARSE_E1_COUNT_MASK);
        break;
      default:
        /* Regular scancode. Set/clear the corresponding bit. */
        scanCode = inByte;
        if (parseState & PARSE_EXTENDED) {
          /* PS/2 Set 2 extended keys: pack the E0-namespace into the
             upper half of the 256-bit matrix so left-Ctrl (0x14) and
             right-Ctrl (0xE0 0x14) don't collide. */
          scanCode |= 0x80;
        }
        {
          int idx = scanCode >> 5;        /* which uint32 in the matrix */
          uint32 mask = 1u << (scanCode & 0x1F);
          if (parseState & PARSE_RELEASE) {
            matrix[idx] &= ~mask;
            events |= EVENTBIT0_KeyboardKeyReleased
                    | EVENTBIT0_KeyboardUpdate;
          } else {
            /* Suppress repeat-press events for a key that's already
               down. PS/2 typeamatic keeps sending the same scancode;
               the host derives auto-repeat from time, not the wire. */
            if (!(matrix[idx] & mask)) {
              events |= EVENTBIT0_KeyboardKeyPressed
                      | EVENTBIT0_KeyboardUpdate;
              /* Caps-lock toggle on fresh press (state is the
               * persistent indicator; LED sync is up to the host
               * sending SetLEDs). */
              if (scanCode == KBSC_CAPS) {
                pod->pod_PrivateData[KB_CAPS_STATE] ^= 1;
              }
              /* CharacterEntered decode -- only for base scancodes
               * (not E0-extended), and only on the press transition
               * so repeat is controlled by the host. Modifier keys
               * themselves don't generate characters. */
              if (!(parseState & PARSE_EXTENDED) && scanCode < 0x80
                  && scanCode != KBSC_LSHIFT && scanCode != KBSC_RSHIFT
                  && scanCode != KBSC_LCTRL  && scanCode != KBSC_LALT
                  && scanCode != KBSC_CAPS) {
                uint32 mods = 0;
                /* Shift state: either shift held. */
                if ((matrix[KBSC_LSHIFT >> 5] & (1u << (KBSC_LSHIFT & 0x1F)))
                 || (matrix[KBSC_RSHIFT >> 5] & (1u << (KBSC_RSHIFT & 0x1F))))
                  mods |= KBM_SHIFT;
                if ((matrix[KBSC_LCTRL >> 5] & (1u << (KBSC_LCTRL & 0x1F)))
                 || (matrix[(KBSC_LCTRL|0x80) >> 5]
                     & (1u << ((KBSC_LCTRL|0x80) & 0x1F))))
                  mods |= KBM_CTRL;
                if ((matrix[KBSC_LALT >> 5] & (1u << (KBSC_LALT & 0x1F)))
                 || (matrix[(KBSC_LALT|0x80) >> 5]
                     & (1u << ((KBSC_LALT|0x80) & 0x1F))))
                  mods |= KBM_ALT;
                if (pod->pod_PrivateData[KB_CAPS_STATE])
                  mods |= KBM_CAPSLOCK;
                {
                  /* Letters honour shift XOR caps-lock; other keys
                   * use the shift table only when shift is held. */
                  uint8 base    = PS2_SC_TO_ASCII[scanCode];
                  uint8 shifted = PS2_SC_TO_ASCII_SHIFTED[scanCode];
                  uint8 ch      = base;
                  int   isLetter = (base >= 'a' && base <= 'z');
                  int   useShifted = (mods & KBM_SHIFT) ? 1 : 0;
                  if (isLetter && (mods & KBM_CAPSLOCK)) useShifted ^= 1;
                  if (useShifted && shifted) ch = shifted;
                  if (ch && (mods & KBM_CTRL) && isLetter)
                    ch = (uint8)(base - 'a' + 1);  /* Ctrl-A..Z -> 0x01..0x1A */
                  if (ch) {
                    pod->pod_PrivateData[KB_CHAR_LATCH] = ch;
                    pod->pod_PrivateData[KB_CHAR_MODS]  = mods;
                    events |= EVENTBIT0_CharacterEntered;
                  }
                }
              }
            }
            matrix[idx] |= mask;
          }
        }
        parseState &= ~(PARSE_RELEASE | PARSE_EXTENDED);
        break;
      }
    }

  stash_last_byte:
    parseState = (parseState & ~PARSE_LASTBYTE_MASK)
               | (((uint32)inByte) << PARSE_LASTBYTE_SHIFT);
    pod->pod_PrivateData[KB_PARSESTATE] = parseState;

    pod->pod_EventsReady[0] = events;
    pod->pod_PrivateData[KB_EVENTS_RDY] = events;
    break;

  case PD_AppendEventFrames:
    events = (interfaceStruct->pi_TriggerMask[0]
              | interfaceStruct->pi_CaptureMask[0])
             & pod->pod_EventsReady[0];
    if (events == 0 && !interfaceStruct->pi_RecoverFromLostEvents) {
      break;
    }

    matrix = (uint32 *) pod->pod_PrivateData[KB_KEYMATRIX];

    if (events & EVENTBIT0_KeyboardKeyPressed) {
      thisFrame = (*interfaceStruct->pi_InitFrame)
                    (EVENTNUM_KeyboardKeyPressed,
                     sizeof (KeyboardEventData),
                     &interfaceStruct->pi_NextFrame,
                     &interfaceStruct->pi_EndOfFrameArea);
      if (thisFrame) {
        StampFrame(thisFrame, pod);
        ked = (KeyboardEventData *)&thisFrame->ef_EventData[0];
        memcpy(ked->ked_KeyMatrix, matrix, sizeof ked->ked_KeyMatrix);
      }
    }

    if (events & EVENTBIT0_KeyboardKeyReleased) {
      thisFrame = (*interfaceStruct->pi_InitFrame)
                    (EVENTNUM_KeyboardKeyReleased,
                     sizeof (KeyboardEventData),
                     &interfaceStruct->pi_NextFrame,
                     &interfaceStruct->pi_EndOfFrameArea);
      if (thisFrame) {
        StampFrame(thisFrame, pod);
        ked = (KeyboardEventData *)&thisFrame->ef_EventData[0];
        memcpy(ked->ked_KeyMatrix, matrix, sizeof ked->ked_KeyMatrix);
      }
    }

    if (interfaceStruct->pi_RecoverFromLostEvents
        || (events & EVENTBIT0_KeyboardUpdate)) {
      thisFrame = (*interfaceStruct->pi_InitFrame)
                    (EVENTNUM_KeyboardUpdate,
                     sizeof (KeyboardEventData),
                     &interfaceStruct->pi_NextFrame,
                     &interfaceStruct->pi_EndOfFrameArea);
      if (thisFrame) {
        StampFrame(thisFrame, pod);
        ked = (KeyboardEventData *)&thisFrame->ef_EventData[0];
        memcpy(ked->ked_KeyMatrix, matrix, sizeof ked->ked_KeyMatrix);
      }
    }

    if (events & EVENTBIT0_KeyboardDataArrived) {
      thisFrame = (*interfaceStruct->pi_InitFrame)
                    (EVENTNUM_KeyboardDataArrived,
                     sizeof (KeyboardEventData),
                     &interfaceStruct->pi_NextFrame,
                     &interfaceStruct->pi_EndOfFrameArea);
      if (thisFrame) {
        StampFrame(thisFrame, pod);
        ked = (KeyboardEventData *)&thisFrame->ef_EventData[0];
        memcpy(ked->ked_KeyMatrix, matrix, sizeof ked->ked_KeyMatrix);
      }
    }

    /* High-level CharacterEntered emission. Set during PD_ParsePodInput
     * when a printable key transitioned to "pressed" -- ships a single
     * ASCII char + modifier-bit summary so apps that just want text
     * input don't need to walk the scancode matrix themselves. The
     * API (EVENTNUM_CharacterEntered, CharacterEventData) was defined
     * in late-1.x portfolio_os and inherited by M2 but the original
     * authors never shipped a driverlet that fired it. */
    if (events & EVENTBIT0_CharacterEntered) {
      thisFrame = (*interfaceStruct->pi_InitFrame)
                    (EVENTNUM_CharacterEntered,
                     sizeof (CharacterEventData),
                     &interfaceStruct->pi_NextFrame,
                     &interfaceStruct->pi_EndOfFrameArea);
      if (thisFrame) {
        CharacterEventData *ced;
        StampFrame(thisFrame, pod);
        ced = (CharacterEventData *)&thisFrame->ef_EventData[0];
        ced->ced_CharacterTyped = pod->pod_PrivateData[KB_CHAR_LATCH];
        ced->ced_ModifierKeys   = pod->pod_PrivateData[KB_CHAR_MODS];
      }
    }

    break;
  case PD_ProcessCommand:
    interfaceStruct->pi_CommandOutLen = 0;
    if (interfaceStruct->pi_CommandIn[0] != GENERIC_Keyboard ||
	interfaceStruct->pi_CommandIn[1] != GENERIC_KEYBOARD_SetLEDs) {
      return MAKEEB(ER_SEVERE,ER_C_STND,ER_NotSupported);
    }
    /* Caller passes 3 bytes:
         [0] GENERIC_Keyboard, [1] GENERIC_KEYBOARD_SetLEDs,
         [2] LED bitmask (KEYBOARD_LED_NUMLOCK / CAPSLOCK / SCROLLLOCK).
       Queue the standard PS/2 0xED set-LEDs command followed by the
       requested state. Output frame goes out next PD_ConstructPodOutput
       cycle. */
    pod->pod_PrivateData[KB_COMMANDOUT] = KBCMD_STATUS;
    pod->pod_PrivateData[KB_DATAOUT]    = interfaceStruct->pi_CommandIn[2]
                                         & (KEYBOARD_LED_SCROLLLOCK
                                          | KEYBOARD_LED_NUMLOCK
                                          | KEYBOARD_LED_CAPSLOCK);
    pod->pod_PrivateData[KB_LEDBITS]    = pod->pod_PrivateData[KB_DATAOUT];
    pod->pod_PrivateData[KB_SENDLEDS]   = TRUE;
    pod->pod_Blipvert = TRUE; /* output bits changed, must send */
    break;
  case PD_ConstructPodOutput:
    DBUG(("Build output for a keyboard\n"));
    dataOut = (pod->pod_PrivateData[KB_COMMANDOUT] << 24) |
      pod->pod_PrivateData[KB_DATAOUT];
    (*interfaceStruct->pi_PackBits)(dataOut,
				    24,
				    FALSE,
				    interfaceStruct->pi_ControlPortBuffers,
				    MB_OUTPUT_SEGMENT);
    break;
  default:
    break;
  }
  return 0;
}

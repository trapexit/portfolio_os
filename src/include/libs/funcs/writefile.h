/***************************************************************\
*								*
* Header file for writefile function                             *
*								*
* By:  Stephen H. Landrum					*
*								*
* Last update:  4-Jan-93					*
*								*
*								*
*								*
\***************************************************************/

#ifdef __cplusplus
extern "C" {
#endif /* __cplusplus */

int32 OpenMacLink (void);
int32 WriteFile (char *filename, char *buf, uint32 count);

#ifdef __cplusplus
}
#endif /* __cplusplus */


#import "XPVietQR.h"
@implementation XPVietQR
+ (NSString *)field:(NSString *)tag value:(NSString *)value {
    if (value.length==0||value.length>99) return @"";
    return [NSString stringWithFormat:@"%@%02lu%@",tag,(unsigned long)value.length,value];
}
+ (NSString *)ascii:(NSString *)s {
    NSString *d=[s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
    NSMutableString *r=[NSMutableString string];
    for (NSUInteger i=0;i<d.length;i++){unichar c=[d characterAtIndex:i];
        if ((c>='A'&&c<='Z')||(c>='a'&&c<='z')||(c>='0'&&c<='9')||c==' ') [r appendFormat:@"%C",c];}
    return [[r stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] uppercaseString];
}
+ (uint16_t)crc16:(NSString *)s {
    uint16_t crc=0xFFFF; NSData *data=[s dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *b=data.bytes;
    for (NSUInteger i=0;i<data.length;i++){crc^=((uint16_t)b[i]<<8);
        for(int j=0;j<8;j++) crc=(crc&0x8000)?((crc<<1)^0x1021):(crc<<1);}
    return crc;
}
+ (NSString *)payloadWithBankBIN:(NSString *)bin account:(NSString *)account name:(NSString *)name amount:(NSString *)amount note:(NSString *)note {
    @try{
    bin=[[bin componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] componentsJoinedByString:@""];
    account=[[account componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] componentsJoinedByString:@""];
    if (bin.length==0||account.length==0) return nil;
    NSString *amt=[[amount componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@",. "]] componentsJoinedByString:@""];
    BOOL hasAmt=amt.length>0 && [amt rangeOfCharacterFromSet:
        [NSCharacterSet decimalDigitCharacterSet].invertedSet].location==NSNotFound;
    NSString *beneficiary=[NSString stringWithFormat:@"%@%@",
        [self field:@"00" value:bin],[self field:@"01" value:account]];
    NSString *merchant=[NSString stringWithFormat:@"%@%@%@",
        [self field:@"00" value:@"A000000727"],
        [self field:@"01" value:beneficiary],
        [self field:@"02" value:@"QRIBFTTA"]];
    NSMutableString *p=[NSMutableString string];
    [p appendString:[self field:@"00" value:@"01"]];
    [p appendString:[self field:@"01" value:hasAmt?@"12":@"11"]];
    [p appendString:[self field:@"38" value:merchant]];
    [p appendString:[self field:@"53" value:@"704"]];
    if (hasAmt) [p appendString:[self field:@"54" value:amt]];
    [p appendString:[self field:@"58" value:@"VN"]];
    NSString *n=[self ascii:name?:@""];
    if (n.length>25) n=[n substringToIndex:25];
    if (n.length) [p appendString:[self field:@"59" value:n]];
    NSString *nt=[self ascii:note?:@""];
    if (nt.length>50) nt=[nt substringToIndex:50];
    if (nt.length) [p appendString:[self field:@"62" value:[self field:@"08" value:nt]]];
    [p appendString:@"6304"];
    [p appendFormat:@"%04X",[self crc16:p]];
    return p;
    }@catch(NSException *e){return nil;}
}
@end

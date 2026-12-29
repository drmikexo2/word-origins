// Read the compiled bundle directly without activating Dictionary or a Look Up panel.
#import <CoreServices/CoreServices.h>
#import <Foundation/Foundation.h>

extern DCSDictionaryRef DCSDictionaryCreate(CFURLRef);
extern CFArrayRef DCSCopyRecordsForSearchString(DCSDictionaryRef, CFStringRef, CFIndex, CFIndex);
extern CFTypeRef DCSCopyRecordForReference(DCSDictionaryRef, CFStringRef);
extern CFTypeRef DCSRecordCopyData(CFTypeRef, CFIndex);

static NSXMLDocument *document(CFTypeRef record) {
    if (!record) return nil;
    id markup = CFBridgingRelease(DCSRecordCopyData(record, 1));
    NSData *data = [markup isKindOfClass:NSString.class]
        ? [markup dataUsingEncoding:NSUTF8StringEncoding] : markup;
    if (!data) return nil;
    return [[NSXMLDocument alloc] initWithData:data options:NSXMLNodeLoadExternalEntitiesNever error:nil];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2 && argc != 3) return 2;
        NSURL *url = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        DCSDictionaryRef dict = DCSDictionaryCreate((__bridge CFURLRef)url);
        if (!dict) return 1;
        if (argc == 3) {
            NSString *word = @(argv[2]);
            NSArray *matches = CFBridgingRelease(DCSCopyRecordsForSearchString(dict, (__bridge CFStringRef)word, 0, 10));
            for (id record in matches) {
                NSXMLDocument *entry = document((__bridge CFTypeRef)record);
                if (entry.rootElement) puts(entry.rootElement.XMLString.UTF8String);
            }
            CFRelease(dict);
            return 0;
        }
        NSArray *records = CFBridgingRelease(DCSCopyRecordsForSearchString(dict, CFSTR("interceder"), 0, 10));
        for (id record in records) {
            NSXMLDocument *source = document((__bridge CFTypeRef)record);
            for (NSXMLElement *link in [source nodesForXPath:@"//a" error:nil]) {
                if (![link.stringValue hasPrefix:@"interc"]) continue;
                NSArray *parts = [[link attributeForName:@"href"].stringValue componentsSeparatedByString:@":"];
                if (parts.count < 3 || ![parts[0] isEqual:@"x-dictionary"] || ![parts[1] isEqual:@"r"]) continue;
                CFTypeRef target = DCSCopyRecordForReference(dict, (__bridge CFStringRef)parts[2]);
                NSXMLDocument *destination = document(target);
                if (target) CFRelease(target);
                NSArray *latin = [destination nodesForXPath:@"//span[@class='language' and text()='Latin']" error:nil];
                if (latin.count) {
                    puts("Dictionary Services followed interceder to its Latin entry.");
                    CFRelease(dict);
                    return 0;
                }
            }
        }
        fprintf(stderr, "Dictionary Services could not follow the Spanish interceder reference to Latin.\n");
        CFRelease(dict);
        return 1;
    }
}

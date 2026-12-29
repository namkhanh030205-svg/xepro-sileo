#import <Preferences/PSViewController.h>

/// Danh sách app đã cài, gạt bật/tắt để chọn app hiện lên CarPlay.
/// PHẢI kế thừa PSViewController (không phải UITableViewController):
/// Preferences gọi setSpecifier:/setRootController: lên detail controller
/// của PSLinkCell, lớp thường không có các selector này sẽ crash ngay khi bấm.
@interface XPAppPickerController : PSViewController
@end

#import <Cocoa/Cocoa.h>
#import <mach/mach.h>
#import <mach/processor_info.h>
#import <mach/mach_host.h>

// MARK: - CPU & Memory Monitor

@interface SystemMonitor : NSObject
- (double)getCPUUsage;
- (double)getMemoryUsage;
- (NSString *)getMemoryUsageString;
@end

@implementation SystemMonitor {
    host_cpu_load_info_data_t _loadPrevious;
    BOOL _isFirstCall;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _isFirstCall = YES;
        mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
        host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)&_loadPrevious, &count);
    }
    return self;
}

- (double)getCPUUsage {
    host_cpu_load_info_data_t load;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    kern_return_t result = host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)&load, &count);
    
    if (result != KERN_SUCCESS) {
        return 0.0;
    }
    
    if (_isFirstCall) {
        _isFirstCall = NO;
        _loadPrevious = load;
        return 0.0;
    }
    
    unsigned long long userDiff = load.cpu_ticks[CPU_STATE_USER] - _loadPrevious.cpu_ticks[CPU_STATE_USER];
    unsigned long long sysDiff = load.cpu_ticks[CPU_STATE_SYSTEM] - _loadPrevious.cpu_ticks[CPU_STATE_SYSTEM];
    unsigned long long idleDiff = load.cpu_ticks[CPU_STATE_IDLE] - _loadPrevious.cpu_ticks[CPU_STATE_IDLE];
    unsigned long long niceDiff = load.cpu_ticks[CPU_STATE_NICE] - _loadPrevious.cpu_ticks[CPU_STATE_NICE];
    
    unsigned long long totalTicks = userDiff + sysDiff + idleDiff + niceDiff;
    
    if (totalTicks == 0) return 0.0;
    
    double sys = (double)sysDiff / totalTicks;
    double user = (double)userDiff / totalTicks;
    double nice = (double)niceDiff / totalTicks;
    
    _loadPrevious = load;
    
    return sys + user + nice;
}

- (double)getMemoryUsage {
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    vm_statistics64_data_t vm_stat;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm_stat, &count) != KERN_SUCCESS) {
        return 0.0;
    }
    
    unsigned long long physicalMemory = [[NSProcessInfo processInfo] physicalMemory];
    
    // Calculate used memory (active + wired + compressed usually, but let's stick to simple active+wired for "usage")
    // Or better: (Total - Free - Inactive) / Total
    // MacOS memory accounting is complex. Let's use: (Active + Wired) / Total for a rough estimate.
    
    unsigned long long active = vm_stat.active_count * vm_kernel_page_size;
    unsigned long long wired = vm_stat.wire_count * vm_kernel_page_size;
    unsigned long long compressed = vm_stat.compressor_page_count * vm_kernel_page_size;
    
    unsigned long long used = active + wired + compressed;
    
    return (double)used / physicalMemory;
}

- (NSString *)getMemoryUsageString {
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    vm_statistics64_data_t vm_stat;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm_stat, &count) != KERN_SUCCESS) {
        return @"N/A";
    }
    
    unsigned long long active = vm_stat.active_count * vm_kernel_page_size;
    unsigned long long wired = vm_stat.wire_count * vm_kernel_page_size;
    unsigned long long compressed = vm_stat.compressor_page_count * vm_kernel_page_size;
    unsigned long long used = active + wired + compressed;
    
    NSByteCountFormatter *formatter = [[NSByteCountFormatter alloc] init];
    formatter.countStyle = NSByteCountFormatterCountStyleMemory;
    return [formatter stringFromByteCount:used];
}

@end

// MARK: - Info View Controller

@interface InfoViewController : NSViewController
@property (strong) NSTextField *cpuLabel;
@property (strong) NSTextField *memLabel;
@property (strong) SystemMonitor *monitor;
@property (strong) NSTimer *updateTimer;
@end

@implementation InfoViewController

- (instancetype)init {
    self = [super init];
    if (self) {
        _monitor = [[SystemMonitor alloc] init];
    }
    return self;
}

- (void)loadView {
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 120)];
    self.view = view;
    
    NSTextField *titleLabel = [self createLabel:@"RunCat Stats" y:90 bold:YES];
    [view addSubview:titleLabel];
    
    self.cpuLabel = [self createLabel:@"CPU: --" y:65 bold:NO];
    [view addSubview:self.cpuLabel];
    
    self.memLabel = [self createLabel:@"Mem: --" y:40 bold:NO];
    [view addSubview:self.memLabel];
    
    NSButton *quitButton = [NSButton buttonWithTitle:@"Quit" target:NSApp action:@selector(terminate:)];
    quitButton.frame = NSMakeRect(20, 10, 160, 25);
    quitButton.bezelStyle = NSBezelStyleRounded;
    [view addSubview:quitButton];
}

- (NSTextField *)createLabel:(NSString *)text y:(CGFloat)y bold:(BOOL)bold {
    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(20, y, 160, 20)];
    label.stringValue = text;
    label.editable = NO;
    label.bordered = NO;
    label.backgroundColor = [NSColor clearColor];
    if (bold) {
        label.font = [NSFont boldSystemFontOfSize:13];
    }
    return label;
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self updateStats];
    self.updateTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(updateStats) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear {
    [super viewWillDisappear];
    [self.updateTimer invalidate];
    self.updateTimer = nil;
}

- (void)updateStats {
    if (!self.monitor) return;
    double cpu = [self.monitor getCPUUsage] * 100.0;
    NSString *memStr = [self.monitor getMemoryUsageString];
    double memPercent = [self.monitor getMemoryUsage] * 100.0;
    
    self.cpuLabel.stringValue = [NSString stringWithFormat:@"CPU: %.1f%%", cpu];
    self.memLabel.stringValue = [NSString stringWithFormat:@"Mem: %@ (%.1f%%)", memStr, memPercent];
}

@end

// MARK: - App Delegate

@interface AppDelegate : NSObject <NSApplicationDelegate, NSPopoverDelegate>
@property (strong) NSStatusItem *statusItem;
@property (strong) SystemMonitor *systemMonitor;
@property (strong) NSArray<NSImage *> *runningFrames;
@property (assign) NSInteger currentFrameIndex;
@property (strong) NSPopover *popover;
@property (strong) id eventMonitor;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification {
    // Hide from Dock
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    
    self.systemMonitor = [[SystemMonitor alloc] init];
    
    // Load running images
    NSMutableArray *loadedRunningFrames = [NSMutableArray array];
    for (int i = 0; i < 5; i++) {
        NSString *imageName = [NSString stringWithFormat:@"cat_%d", i];
        NSString *path = [[NSBundle mainBundle] pathForResource:imageName ofType:@"png"];
        if (path) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
            if (img) {
                [img setSize:NSMakeSize(22, 22)];
                [img setTemplate:YES];
                [loadedRunningFrames addObject:img];
            }
        }
    }
    self.runningFrames = loadedRunningFrames;
    
    self.currentFrameIndex = 0;
    
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    
    if (self.statusItem.button) {
        if (self.runningFrames.count > 0) {
            self.statusItem.button.image = self.runningFrames[0];
            self.statusItem.button.imagePosition = NSImageOnly;
        } else {
            self.statusItem.button.title = @"?";
        }
        self.statusItem.button.target = self;
        self.statusItem.button.action = @selector(togglePopover:);
    }
    
    // Setup Popover
    self.popover = [[NSPopover alloc] init];
    self.popover.behavior = NSPopoverBehaviorTransient;
    InfoViewController *vc = [[InfoViewController alloc] init];
    // vc.monitor is now self-managed
    self.popover.contentViewController = vc;
    self.popover.delegate = self;
    
    [self scheduleNextFrame];
}

- (void)togglePopover:(id)sender {
    if (self.popover.shown) {
        [self.popover close];
    } else {
        [self.popover showRelativeToRect:self.statusItem.button.bounds ofView:self.statusItem.button preferredEdge:NSRectEdgeMinY];
        
        // Close popover when clicking outside
        if (self.eventMonitor) {
            [NSEvent removeMonitor:self.eventMonitor];
        }
        self.eventMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown) handler:^(NSEvent *event) {
            if (self.popover.shown) {
                [self.popover close];
            }
        }];
    }
}

- (void)popoverDidClose:(NSNotification *)notification {
    if (self.eventMonitor) {
        [NSEvent removeMonitor:self.eventMonitor];
        self.eventMonitor = nil;
    }
}

- (void)scheduleNextFrame {
    double cpu = [self.systemMonitor getCPUUsage];
    double mem = [self.systemMonitor getMemoryUsage];
    
    // Use the higher of CPU or Memory usage to drive animation speed
    double usage = MAX(cpu, mem);
    
    // Run mode: speed increases with usage
    double minDelay = 0.02; // Fast run
    double maxDelay = 0.2;  // Start of run
    double clampedUsage = MAX(MIN(usage, 1.0), 0.0);
    double delay = maxDelay - (clampedUsage * (maxDelay - minDelay));
    
    [self updateFrame];
    
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf scheduleNextFrame];
    });
}

- (void)updateFrame {
    NSArray<NSImage *> *targetFrames = self.runningFrames;
    if (!self.statusItem.button || targetFrames.count == 0) return;
    
    self.currentFrameIndex = (self.currentFrameIndex + 1) % targetFrames.count;
    self.statusItem.button.image = targetFrames[self.currentFrameIndex];
}

@end

// MARK: - Main

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}

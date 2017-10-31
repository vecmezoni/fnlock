import Cocoa

@NSApplicationMain
class AppDelegate: NSObject, NSApplicationDelegate {

    @IBOutlet weak var menu: NSMenu!

    @IBAction func quitClicked(sender: AnyObject) {
        NSApplication.shared().terminate(self)
    }

    let statusItem = NSStatusBar.system().statusItem(withLength: NSVariableStatusItemLength)
    let iconOff = NSImage(named: "icon-off")
    let iconOn = NSImage(named: "icon-on")

    func applicationDidFinishLaunching(aNotification: NSNotification) {
        deduplicateRunningInstances()

        statusItem.menu = menu

        iconOff?.isTemplate = true
        iconOn?.isTemplate = true

        statusItem.image = iconOn

        let fnLock = FnLock.singleton
        let daemon = Thread(target: fnLock, selector: #selector(RunLoop.run), object: nil)

        DispatchQueue.global(qos: .background).async {
            print("This is run on the background queue")
            
            DispatchQueue.main.async {
                print("This is run on the main queue, after the previous code in outer block")
            }
        }
        
        fnLock.onStateChange = changeIcon
        changeIcon(state: fnLock.state)
        daemon.start()
    }

    func changeIcon(state: Bool) {
        statusItem.image = state ? iconOn : iconOff
    }

    func deduplicateRunningInstances() {
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).count > 1 {
            let alert = NSAlert()
            alert.messageText = "Another copy of fnlock is already running."
            alert.informativeText = "This copy will now quit."
            alert.runModal()
            NSApplication.shared().terminate(self)
        }
    }

}

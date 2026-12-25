import AppKit

signal(SIGPIPE,SIG_IGN)
let application=NSApplication.shared
let delegate=App()
application.delegate=delegate
application.run()

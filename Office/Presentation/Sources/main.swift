import AppKit

// «Презентация» (Presentation): создание и правка файлов .pptx
let app = NSApplication.shared
_ = DocController()          // первый созданный контроллер становится общим
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

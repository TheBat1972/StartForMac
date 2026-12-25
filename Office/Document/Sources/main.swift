import AppKit

// «Документ» (Document): создание и правка файлов .docx
let app = NSApplication.shared
_ = DocController()          // первый созданный контроллер становится общим
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

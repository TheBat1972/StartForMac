import AppKit

// «Таблица» (Table): создание и правка книг .xlsx
let app = NSApplication.shared
_ = DocController()          // первый созданный контроллер становится общим
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

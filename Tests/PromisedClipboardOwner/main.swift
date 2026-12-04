import AppKit
final class Owner: NSObject, NSPasteboardItemDataProvider {
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        Thread.sleep(forTimeInterval: 2)
        item.setData(Data("synthetic-promised-png".utf8), forType: type)
    }
}
let board = NSPasteboard(name: NSPasteboard.Name(CommandLine.arguments[1]))
let owner = Owner()
let item = NSPasteboardItem()
item.setDataProvider(owner, forTypes: [.png])
board.clearContents()
precondition(board.writeObjects([item]))
print("READY")
fflush(stdout)
RunLoop.current.run(until: Date().addingTimeInterval(12))

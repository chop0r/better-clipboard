import AppKit
let pb = NSPasteboard.withUniqueName()
defer { pb.releaseGlobally() }
let text = "BC04-UNIT: Привет! Ёлка 🧪"
let item = ClipItem(kind: .text, text: text, hash: "t:" + text, date: Date(), app: "Test")
precondition(Paster.write(item, to: pb))
precondition(pb.string(forType: .string) == text)
print("PASS actual Paster writes exact Unicode into isolated pasteboard")
let missing = ClipItem(kind: .image, imageFile: "does-not-exist.png", hash: "i:missing", date: Date())
precondition(!Paster.write(missing, to: pb))
precondition(pb.string(forType: .string) == text)
print("PASS missing image preserves previous clipboard content")
let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
for y in 0..<4 { for x in 0..<8 {
    let offset = y * image.bytesPerRow + x * 4
    let pixels = image.bitmapData!
    pixels[offset] = 255; pixels[offset + 1] = 0
    pixels[offset + 2] = 0; pixels[offset + 3] = 255
} }
let png = image.representation(using: .png, properties: [:])!
let file = ClipStore.shared.writeImage(png)!
let picture = ClipItem(kind: .image, imageFile: file, hash: "i:" + sha(png), date: Date())
precondition(Paster.write(picture, to: pb))
precondition(pb.data(forType: .png) == png)
precondition(pb.data(forType: .tiff) != nil)
precondition(pb.string(forType: .string) == nil)
print("PASS actual Paster writes PNG/TIFF without stale text")
let store = ClipStore.shared
store.add(picture)
store.togglePin(store.items[0].id)
let originalID = store.items[0].id
store.add(ClipItem(kind: .image, imageFile: file, hash: picture.hash, date: Date(), sourceDevice: "Test device"))
precondition(store.items[0].id == originalID && store.items[0].pinned)
precondition(store.storedImageFile(hash: picture.hash) == file)
precondition(Paster.write(store.items[0], to: pb))
precondition(pb.data(forType: .png) == png)
print("PASS repeated received PNG preserves backing file, identity, pin and paste bytes")
let duplicateFile = store.writeImage(png)!
store.add(ClipItem(kind: .image, imageFile: duplicateFile, hash: picture.hash, date: Date()))
precondition(store.storedImageFile(hash: picture.hash) == file)
precondition(!FileManager.default.fileExists(atPath: store.dir.appendingPathComponent("images").appendingPathComponent(duplicateFile).path))
print("PASS duplicate PNG removes only its redundant new file")
try FileManager.default.removeItem(at: store.imageURL(store.items[0])!)
precondition(store.storedImageFile(hash: picture.hash) == nil)
let repaired = store.writeImage(png)!
store.add(ClipItem(kind: .image, imageFile: repaired, hash: picture.hash, date: Date()))
precondition(store.items[0].id == originalID && store.items[0].pinned)
precondition(store.storedImageFile(hash: picture.hash) == repaired)
precondition(Paster.write(store.items[0], to: pb) && pb.data(forType: .png) == png)
print("PASS re-received PNG repairs a missing backing file without losing pin/history identity")

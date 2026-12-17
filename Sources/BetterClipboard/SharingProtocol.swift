import Foundation

enum SharingProtocol {
  struct Event: Decodable {
    var type: String
    var ID: String?, Name: String?, Mode: String?, Code: String?, Text: String?, Kind: String?
    var Data: Foundation.Data?
    var Trusted: Bool?, Connected: Bool?, Paused: Bool?, SupportsFiles: Bool?, Apply: Bool?
    var TransferID: String?, ReplacesID: String?, Direction: String?, State: String?, Title: String?
    var ItemCount: Int?
    var TransferredBytes: Int64?, TotalBytes: Int64?, SpeedBytesPerSec: Int64?, RemainingSeconds: Int64?
    var CanCancel: Bool?, CanRetry: Bool?
    var Paths: [String]?
    enum CodingKeys: String, CodingKey {
      case type = "Type"
      case ID, Name, Mode, Code, Text, Kind, Data, Trusted, Connected, Paused, SupportsFiles, Apply
      case TransferID, ReplacesID, Direction, State, Title, ItemCount
      case TransferredBytes, TotalBytes, SpeedBytesPerSec, RemainingSeconds
      case CanCancel, CanRetry, Paths
    }
  }
  struct Command: Encodable {
    var type: String
    var Mode: String?, ID: String?, Approved: Bool?, Paused: Bool?
    var Clipboard: Bool?, Files: Bool?
    var Kind: String?, Data: Foundation.Data?
    var Paths: [String]?, TransferID: String?
    enum CodingKeys: String, CodingKey {
      case type = "Type"
      case Mode, ID, Approved, Paused, Clipboard, Files, Kind, Data, Paths, TransferID
    }
  }
}

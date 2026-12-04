import Foundation

enum SharingProtocol {
  struct Event: Decodable {
    var type: String
    var ID: String?, Name: String?, Mode: String?, Code: String?, Text: String?, Kind: String?
    var Data: Foundation.Data?
    var Trusted: Bool?, Connected: Bool?, Apply: Bool?
    enum CodingKeys: String, CodingKey {
      case type = "Type"
      case ID, Name, Mode, Code, Text, Kind, Data, Trusted, Connected, Apply
    }
  }
  struct Command: Encodable {
    var type: String
    var Mode: String?, ID: String?, Approved: Bool?, Kind: String?, Data: Foundation.Data?
    enum CodingKeys: String, CodingKey {
      case type = "Type"
      case Mode, ID, Approved, Kind, Data
    }
  }
}

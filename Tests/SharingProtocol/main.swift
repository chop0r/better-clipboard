import Foundation

func check(_ value: Bool, _ message: String) { if !value { fatalError(message) } }
let payload = Data("Привет, Ёжик! 🧪".utf8)
let command = SharingProtocol.Command(type: "send", ID: "device-id", Kind: "text", Data: payload)
let encoded = try JSONEncoder().encode(command)
let object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
check(object["Type"] as? String == "send", "helper command type key changed")
check(object["ID"] as? String == "device-id", "destination missing")
check(object["Data"] as? String == payload.base64EncodedString(), "helper bytes changed")
let incoming: [String: Any] = ["Type":"received", "ID":"device-id", "Name":"Windows", "Kind":"text", "Data":payload.base64EncodedString(), "Apply":true, "Trusted":true, "Connected":false]
let event = try JSONDecoder().decode(SharingProtocol.Event.self, from: JSONSerialization.data(withJSONObject: incoming))
check(event.type == "received" && event.Data == payload && event.Apply == true, "received event changed")
let errorEvent = try JSONDecoder().decode(SharingProtocol.Event.self, from: Data("{\"Type\":\"error\",\"Text\":\"not paired\",\"Trusted\":false,\"Connected\":false,\"Apply\":false}".utf8))
check(errorEvent.Text == "not paired" && errorEvent.Code == nil, "optional event fields failed")
print("PASS macOS/helper JSON command and event compatibility, Unicode/base64 and optional fields")

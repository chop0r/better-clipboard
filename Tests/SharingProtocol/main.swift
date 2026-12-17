import Foundation

func check(_ value: Bool, _ message: String) { if !value { fatalError(message) } }
let payload = Data("Привет, Ёжик! 🧪".utf8)
let command = SharingProtocol.Command(type: "send", ID: "device-id", Kind: "text", Data: payload)
let encoded = try JSONEncoder().encode(command)
let object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
check(object["Type"] as? String == "send", "helper command type key changed")
check(object["ID"] as? String == "device-id", "destination missing")
check(object["Data"] as? String == payload.base64EncodedString(), "helper bytes changed")

let fileCmd = SharingProtocol.Command(type: "send_files", Paths: ["/Users/test/Проект", "/Users/test/Отчёт.pdf"])
let fileObj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fileCmd)) as! [String: Any]
check(fileObj["Type"] as? String == "send_files" && (fileObj["Paths"] as? [String])?.count == 2, "send_files encoding failed")

let pauseCmd = SharingProtocol.Command(type: "pause", ID: "peer-1", Paused: true)
let pauseObj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(pauseCmd)) as! [String: Any]
check(pauseObj["Type"] as? String == "pause" && pauseObj["Paused"] as? Bool == true, "pause encoding failed")

let policyCmd = SharingProtocol.Command(type: "policy", Clipboard: true, Files: false)
let policyObj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(policyCmd)) as! [String: Any]
check(policyObj["Clipboard"] as? Bool == true && policyObj["Files"] as? Bool == false, "policy encoding failed")

let incoming: [String: Any] = ["Type":"received", "ID":"device-id", "Name":"Windows", "Kind":"text", "Data":payload.base64EncodedString(), "Apply":true, "Trusted":true, "Connected":false]
let event = try JSONDecoder().decode(SharingProtocol.Event.self, from: JSONSerialization.data(withJSONObject: incoming))
check(event.type == "received" && event.Data == payload && event.Apply == true, "received event changed")

let transferJSON: [String: Any] = [
    "Type": "file_transfer",
    "ID": "win-1",
    "Name": "Windows-PC",
    "TransferID": "0123456789abcdef",
    "Direction": "incoming",
    "State": "ready",
    "Title": "Проект (+1)",
    "ItemCount": 2,
    "TransferredBytes": 1_048_576,
    "TotalBytes": 1_048_576,
    "SpeedBytesPerSec": 52_428_800,
    "RemainingSeconds": 0,
    "Apply": true,
    "Paths": ["/tmp/ready-1/files/Проект", "/tmp/ready-1/files/Файл.txt"]
]
let trEvent = try JSONDecoder().decode(SharingProtocol.Event.self, from: JSONSerialization.data(withJSONObject: transferJSON))
check(trEvent.type == "file_transfer" && trEvent.State == "ready" && trEvent.Paths?.count == 2 && trEvent.Apply == true, "file_transfer event decoding failed")

let pausedDevice = try JSONDecoder().decode(SharingProtocol.Event.self, from: Data("{\"Type\":\"device\",\"ID\":\"win-1\",\"Name\":\"Windows\",\"Trusted\":true,\"Connected\":false,\"Paused\":true,\"SupportsFiles\":true}".utf8))
check(pausedDevice.Paused == true && pausedDevice.SupportsFiles == true, "paused/supportsFiles decoding failed")

let errorEvent = try JSONDecoder().decode(SharingProtocol.Event.self, from: Data("{\"Type\":\"error\",\"Text\":\"not paired\",\"Trusted\":false,\"Connected\":false,\"Apply\":false}".utf8))
check(errorEvent.Text == "not paired" && errorEvent.Code == nil, "optional event fields failed")
print("PASS macOS/helper JSON command and event compatibility, file_transfer, policy, pause, Unicode/base64 and optional fields")

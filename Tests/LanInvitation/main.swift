import Foundation
let object: [String:Any] = ["Version":1,"Address":"127.0.0.1:12345","Pin":String(repeating:"0",count:64),"Token":String(repeating:"a",count:43)]
let encoded = try JSONSerialization.data(withJSONObject: object).base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
precondition(LanInvitation.containsCredentials("BC1-" + encoded))
precondition(LanInvitation.containsCredentials(" \n" + encoded + "\n"))
precondition(!LanInvitation.containsCredentials("Привет, мир!"))
precondition(!LanInvitation.containsCredentials(Data("ordinary text".utf8).base64EncodedString()))
precondition(!LanInvitation.containsCredentials("eyJWZXJzaW9uIjoxfQ"))
print("PASS full and prefixless invitation exclusion; ordinary text retained")

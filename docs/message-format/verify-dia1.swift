import Foundation
import CryptoKit
func hex(_ d: Data)->String {d.map{String(format:"%02x",$0)}.joined()}
func data(_ s:String)->Data {Data(stride(from:0,to:s.count,by:2).map{UInt8(s.dropFirst($0).prefix(2),radix:16)!})}
struct Sample:Decodable{let text,companion:String}
struct Cases:Decodable{let public_key,contact:String;let reports:[Sample]}
let c=try JSONDecoder().decode(Cases.self,from:Data(contentsOf:URL(fileURLWithPath:"docs/message-format/dia1-vectors.json")))
let pk=data(c.public_key)
let k=try Curve25519.Signing.PublicKey(rawRepresentation:pk)
var b=String(c.contact.dropFirst(5)).replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
while b.count%4 != 0 {b+="="}
let qr=Data(base64Encoded:b)!
precondition(qr.prefix(32)==pk && k.isValidSignature(qr.suffix(64),for:Data("Decentral IA contact v1\0".utf8)+qr.dropLast(64)))
for r in c.reports{
 let d=data(r.companion)
 let rid=Data(SHA256.hash(data:d.prefix(44)).prefix(16))
 precondition(d.count==152 && r.text.hasSuffix(" [D1:"+hex(rid)+"]"))
 precondition(Data(SHA256.hash(data:Data(r.text.utf8)))==d[56..<88])
 precondition(k.isValidSignature(d.suffix(64),for:d.prefix(88)+rid))
 precondition(!k.isValidSignature(d.suffix(64),for:d.prefix(88)+rid+Data([1])))
}
print("CryptoKit verified both companions and QR contact")

import Foundation
import CryptoKit
@main struct Probe {
 static func main() throws {
  if CommandLine.arguments.contains("broken"){return}
  guard let path=ProcessInfo.processInfo.environment["TIMECRAFT_SUPPORT_DIR"],path.contains("tc-fixture") else {fatalError()}
  let fm=FileManager.default, root=URL(fileURLWithPath:path), out=URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("output")
  let p=Project(name:"Example Project"), t=TaskItem(projectID:p.id,name:"Design")
  var e=TimeEntry(taskID:t.id,start:Date(timeIntervalSince1970:1797265800),end:Date(timeIntervalSince1970:1797269400),note:"งาน / sample")
  e.diary="PRIVATE_FIXTURE"; e.rating=4; e.tags=["ไทย","ux"]
  var d=AppData(); d.projects=[p]; d.tasks=[t]; d.entries=[e]
  let s=Store.shared; s.data=d; s.saveNow()
  try fm.copyItem(at:s.fileURL,to:out.appendingPathComponent("data.json"))
  let sync=SyncEngine.shared; precondition(!sync.shareDiary)
  let remote=sync.connect(to:out)
  let log=remote.appendingPathComponent(sync.deviceID+".jsonl")
  let raw=try String(contentsOf:log,encoding:.utf8)
  let clean="{\"app\":\"TimeCraft\",\"d\":\""+sync.deviceID+"\",\"hdr\":1,\"n\":\"Fixture Mac\"}\n"+raw.split(separator:"\n").dropFirst().joined(separator:"\n")+"\n"
  try Data(clean.utf8).write(to:log)
  let salt=Data(0..<16), key=try Vault.key("TC-TEST-ONLY-ไทย-2026",salt)
  let ck=try AES.GCM.seal(Data("TimeCraft".utf8),using:key).combined!
  let enc=remote.appendingPathComponent(AttachmentSync.folderName)
  try fm.createDirectory(at:enc,withIntermediateDirectories:true)
  try JSONEncoder().encode(AttachmentSync.KeyFile(version:1,salt:salt,check:ck)).write(to:enc.appendingPathComponent("attachments-key.json"))
  let dir=SessionFiles.directory(root,e.id); try fm.createDirectory(at:dir,withIntermediateDirectories:true)
  let file=dir.appendingPathComponent("รายงาน ไทย.txt")
  for i in 1...3 {
    if i<3 {try Data("TC-QA V\(i) ไทย\n".utf8).write(to:file)}
    else {try fm.removeItem(at:file); try AttachmentSync.recordRemoval(local:root,remote:remote,key:key,entryID:e.id,name:file.lastPathComponent)}
    let r=AttachmentSync.exchange(entries:[e.id],local:root,remote:remote,key:key,now:Date(timeIntervalSince1970:1797269400+Double(i)))
    print(r.summary,r.problems); precondition(r.problems.isEmpty && r.removed+r.sent==1)
  }
 }
}

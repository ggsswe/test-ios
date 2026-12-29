import Foundation
let sample = Word.make(["清页 & <测试>\n  00123", "第二页 English 📝"])
try sample.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

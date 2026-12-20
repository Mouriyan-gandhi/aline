import Foundation
@main struct CompanyIdentitySmoke {
 static func main() throws {
  for name in ["Apple Inc.", " Apple  ", "APPLE"] { precondition(CompanyIdentity.assetName(for: name) == CompanyIdentity.assetName(for: "Apple")) }
  precondition(CompanyIdentity.assetName(for: "NVIDIA Corporation") == CompanyIdentity.assetName(for: "NVIDIA"))
  precondition(CompanyIdentity.assetName(for: "Google India") == CompanyIdentity.assetName(for: "Google"))
  precondition(CompanyIdentity.assetName(for: "Morgan Stanley") == "company_original_morganstanley")
  precondition(CompanyIdentity.assetName(for: "Morgan Stanley") != CompanyIdentity.assetName(for: "J.P. Morgan Chase & Co."))
  for name in ["Silicon Labs", "Silicon Labs Inc.", "Falcon", "Falcon Ltd.", "Pineapple Labs", "Jane Technologies", "🚀", ""] {
   precondition(CompanyIdentity.assetName(for: name) == nil, "Held or unrelated company must use neutral symbol: \(name)")
  }
  let source = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1]) : URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("ThirdParty/CompanyLogos/sources.json")
  struct Source: Decodable { let company: String; let status: String; let asset_name: String? }
  let rows = try JSONDecoder().decode([Source].self, from: Data(contentsOf: source))
  for row in rows {
   precondition(CompanyIdentity.assetName(for: row.company) == row.asset_name, "Wrong brand: \(row.company)")
  }
  precondition(rows.filter { $0.status == "selected" }.count == 422)
  precondition(rows.filter { $0.status != "selected" }.count == 2)
  print("Company identity passed: 422 bundled original logos, two neutral holds, aliases and unrelated-brand isolation.")
 }
}

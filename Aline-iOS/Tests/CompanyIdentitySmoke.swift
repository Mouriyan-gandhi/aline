import Foundation
@main struct CompanyIdentitySmoke {
 static func main() throws {
  for name in ["Apple Inc."," Apple  ","APPLE"] { precondition(CompanyIdentity.assetName(for:name)=="company_apple") }
  precondition(CompanyIdentity.assetName(for:"NVIDIA Corporation")=="company_nvidia")
  precondition(CompanyIdentity.assetName(for:"J.P. Morgan Chase & Co.")=="company_jpmorgan")
  precondition(CompanyIdentity.assetName(for:"Morgan Stanley")==nil)
  for name in ["Solace","Metabase","Credit Suisse","Jane Technologies","Ola Electric","Pineapple Labs"] {
   precondition(CompanyIdentity.assetName(for:name)==nil, "Unrelated companies must not inherit a brand through substring matching")
   precondition(CompanyIdentity.monogram(for:name)?.isEmpty==false)
  }
  precondition(CompanyIdentity.monogram(for:"BNY Mellon")=="BNY")
  precondition(CompanyIdentity.monogram(for:"bny mellon")=="BNY")
  precondition(CompanyIdentity.monogram(for:"Acme Robotics Pvt. Ltd.")=="AR")
  precondition(CompanyIdentity.monogram(for:" \n ")==nil)
  precondition(CompanyIdentity.monogram(for:"🚀")==nil)
  precondition(CompanyIdentity.monogram(for:"東京株式会社") != nil)
  precondition(CompanyIdentity.paletteIndex(for:"Acme Robotics Pvt. Ltd.")==CompanyIdentity.paletteIndex(for:"ACME ROBOTICS"))
  if CommandLine.arguments.count > 1 {
   let names=try JSONDecoder().decode([String].self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
   for name in names {precondition(CompanyIdentity.assetName(for:name) != nil || CompanyIdentity.monogram(for:name) != nil)}
   print("Every one of \(names.count) registry company names resolves to a bundled brand mapping or nonempty fallback monogram.")
  }
  print("Company identity checks passed: legal/case/punctuation aliases, unrelated-brand isolation, meaningful initials, Unicode and stable palette.")
 }
}

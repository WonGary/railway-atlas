import SwiftUI
#if os(macOS)
import CryptoKit
#endif

/// Exact brand names only. A network label must never fill a missing operator.
@MainActor
enum OperatorMarks {
    struct Mark: Decodable {
        let id: String
        let aliases: [String]
        let png: String
        let width, height: Int
    }
    static func normalized(_ name: String) -> String {
        name.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    static func companies(_ name:String) -> [String] {
        let items = name.components(separatedBy: CharacterSet(charactersIn: ";；"))
            .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return items.isEmpty ? [name] : items
    }
    static let byName: [String:Mark] = {
        var bundles = [Bundle.main]
        #if SWIFT_PACKAGE && !ATLAS_STANDALONE_MAC
        bundles.append(Bundle.module)
        #endif
        for bundle in bundles {
            for folder in ["Resources",nil] {
                guard let url = bundle.url(forResource:"operator-marks",withExtension:"json",subdirectory:folder),
                      let bytes = try? Data(contentsOf:url),
                      let rows = try? JSONDecoder().decode([Mark].self,from:bytes) else { continue }
                var result = [String:Mark]()
                for row in rows where row.width > 0 && row.height > 0 {
                    for name in row.aliases { result[normalized(name)] = row }
                }
                #if os(macOS)
                // Optional, versioned local artwork stays outside the signed application.
                if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
                    let file = support.appendingPathComponent("RailwayAtlas/OperatorMarks/supplement-1146.json")
                    if let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                       info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == 1187282,
                       let extra = try? Data(contentsOf: file),
                       SHA256.hash(data: extra).map({ String(format: "%02x", $0) }).joined() == "d47678d7cc66eacea08f4871c1cd26ce9a80355cff87bf5a8b1b3d70e5b56454",
                       let items = try? JSONDecoder().decode([Mark].self, from: extra) {
                        let bundledIDs = Set(rows.map { $0.id })
                        for item in items where !bundledIDs.contains(item.id) {
                            for name in item.aliases where result[normalized(name)] == nil {
                                result[normalized(name)] = item
                            }
                        }
                    }
                }
                #endif
                return result
            }
        }
        return [:]
    }()
    static let cache: NSCache<NSString,CGImage> = {
        let cache = NSCache<NSString,CGImage>()
        cache.countLimit = 48
        return cache
    }()
    static func image(_ mark:Mark) -> CGImage? {
        let key = mark.id as NSString
        if let cached = cache.object(forKey:key) { return cached }
        guard let data = Data(base64Encoded:mark.png),
              let provider = CGDataProvider(data:data as CFData),
              let image = CGImage(pngDataProviderSource:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
              else { return nil }
        cache.setObject(image,forKey:key)
        return image
    }
}

struct OperatorGlyph: View {
    let name: String
    var prominent = false
    var placeholder = false
    @Environment(\.atlasUIScale) private var scale

    var body: some View {
        let size = (prominent ? 30.0 : 23.0) * min(1.35,max(0.94,scale))
        if let mark = OperatorMarks.byName[OperatorMarks.normalized(name)],
           let image = OperatorMarks.image(mark) {
            let ratio = Double(mark.width)/Double(mark.height)
            let width = size * min(1.82,max(1,ratio * 0.76))
            Image(decorative:image,scale:2).resizable().scaledToFit()
                .frame(width:width-7,height:size-7).padding(3.5)
                .background(.white,in:RoundedRectangle(cornerRadius:size*0.24,style:.continuous))
                .overlay { RoundedRectangle(cornerRadius:size*0.24).strokeBorder(.black.opacity(0.10),lineWidth:0.7) }
                .accessibilityHidden(true)
        } else if placeholder {
            Image(systemName:"building.2.fill").foregroundStyle(.secondary)
                .frame(width:size,height:size)
                .background(.quaternary.opacity(0.4),in:RoundedRectangle(cornerRadius:7))
                .accessibilityHidden(true)
        }
    }
}

struct OperatorStamp: View {
    let name:String
    var prominent = true
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            ForEach(Array(OperatorMarks.companies(name).enumerated()),id:\.offset) { _, company in
                HStack(alignment:.center,spacing:7) {
                    OperatorGlyph(name:company,prominent:prominent,placeholder:prominent)
                    Text(verbatim:company).atlasFont(.subheadline.weight(.semibold))
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
        }
    }
}

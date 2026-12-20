import SwiftUI

/// One answer from gifts.py, joined to its recordings before display.
struct Gift: Decodable, Identifiable {
    let gift: String
    let place: String
    let sources: [String]
    var id: String { gift }
    var location: String {
        let phrase = place.hasPrefix("to the ") ? String(place.dropFirst(7)) : place
        return phrase.prefix(1).uppercased() + phrase.dropFirst()
    }
}

struct GiftDeck: Decodable {
    struct Note: Decodable {
        let time: String
        let text: String
    }
    let captures: [String: Note]
    let results: [Gift]
}

/// Add toy-train, toy-drum and toy-skates to Assets.xcassets.
struct GiftFace: View {
    let item: Gift
    let captures: [String: GiftDeck.Note]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(item.gift.capitalized, systemImage: "gift.fill")
                    .font(.system(.title2, design: .serif, weight: .semibold))
                Spacer()
                if let key = item.sources.last, let note = captures[key] {
                    Label(note.time, systemImage: "applewatch")
                        .font(.subheadline.monospacedDigit())
                }
            }.foregroundStyle(Color(red: 0.64, green: 0.04, blue: 0.17))
            Image("toy-" + item.gift, bundle: .main).renderingMode(.original).resizable().scaledToFit().frame(height: 165)
                .frame(maxWidth: .infinity).accessibilityHidden(true)
            Text(item.location)
                .font(.system(size: 32, weight: .semibold, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            if let last = item.sources.last, let note = captures[last] {
                Text("“" + note.text + "”").font(.body).fixedSize(horizontal: false, vertical: true)
            }
            if item.sources.count > 1 {
                DisclosureGroup("Earlier recording", isExpanded: $expanded) {
                    ForEach(item.sources.dropLast(), id: \.self) { key in
                        if let note = captures[key] {
                            Text(note.time + "   “" + note.text + "”")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .font(.callout).padding(.top, 6)
                        }
                    }
                }.tint(.secondary).font(.callout.weight(.medium))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

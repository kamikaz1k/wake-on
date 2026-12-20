import SwiftUI

/// Chooses the globe the whole book stands in. The book stays in view above it and changes at once.
struct StoryGlobesView: View {
    @Binding var style: GlobeStyle
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(GlobeStyle.allCases) { one in
                            Button { style = one } label: {
                                VStack(spacing: 6) {
                                    StoryGlobePicture(style: one)
                                        .padding(8)
                                        .background(one.wall, in: RoundedRectangle(cornerRadius: 14))
                                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, lineWidth: one == style ? 3 : 0) }
                                    Text(one.name).font(.footnote).foregroundStyle(.primary).lineLimit(1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(one.name)
                            .accessibilityAddTraits(one == style ? .isSelected : [])
                            .accessibilityIdentifier("globe-\(one.rawValue)")
                            .id(one)
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .onAppear { scroll.scrollTo(style, anchor: .center) }
            }
            .padding(.bottom, 12)
            .navigationTitle("Globe Style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationBackground(Color(.systemBackground))
        .sensoryFeedback(.selection, trigger: style)
    }
}

import Charts
import SwiftUI

/// The owner's view of the server: estimated cost per person and per day, and the feedback
/// people sent. Only phone builds made by `scripts/deploy-phone.py` carry the admin token
/// (Info.plist `PixieAdminToken`); TestFlight builds don't, so they never show it.
enum Admin {
    static var token: String? { token(info: Bundle.main.infoDictionary ?? [:]) }
    static func token(info: [String: Any]) -> String? {
        guard let value = (info["PixieAdminToken"] as? String)?.trimmingCharacters(in: .whitespaces),
              !value.isEmpty, !value.hasPrefix("$(") else { return nil }
        return value
    }

    struct Summary: Decodable {
        struct Person: Decodable, Identifiable {
            var name: String
            var cost: Double
            var parts: [String: Double]
            var calls: Int
            var minutes: Double
            var lastDay: String
            var build: String
            var id: String { name }
        }
        struct Day: Decodable, Identifiable { var day: String; var cost: Double; var id: String { day } }
        struct Feedback: Decodable, Identifiable {
            var at: String
            var name: String
            var feedback: String
            var context: String?
            var app: String?
            var warnings: [String]?
            var settings: [String]?
            var id: String { at + name }
        }
        var days: Int
        var total: Double
        var unpriced: [String]
        var people: [Person]
        var daily: [Day]
        var feedback: [Feedback]
    }

    static func load(days: Int, token: String) async throws -> Summary {
        guard let server = LobbyServer.url else { throw VoiceError.message("No server in this build.") }
        var request = URLRequest(url: server.appending(path: "v1/admin/summary").appending(queryItems: [.init(name: "days", value: String(days))]))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw VoiceError.message("The server said \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        return try JSONDecoder().decode(Summary.self, from: data)
    }

    static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value < 1 && value > 0 ? 3 : 2)))
    }
}

struct AdminView: View {
    let token: String
    @State private var days = 30
    @State private var summary: Admin.Summary?
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                Picker("Period", selection: $days) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if let problem {
                Section { Text(problem).foregroundStyle(.red) }
            }
            if let summary {
                Section {
                    LabeledContent("Estimated cost", value: Admin.dollars(summary.total))
                    if !summary.daily.isEmpty {
                        Chart(summary.daily) { day in
                            BarMark(x: .value("Day", Self.date(day.day), unit: .day), y: .value("Cost", day.cost))
                        }
                        .chartYAxis { AxisMarks { value in
                            AxisGridLine()
                            AxisValueLabel { if let v = value.as(Double.self) { Text(Admin.dollars(v)) } }
                        } }
                        .frame(height: 140)
                        .accessibilityIdentifier("admin-daily-chart")
                    }
                } footer: {
                    Text(summary.unpriced.isEmpty
                         ? "Estimates from list prices."
                         : "Estimates from list prices. Not counted (no price set): \(summary.unpriced.joined(separator: ", ")).")
                }
                Section("People") {
                    if summary.people.isEmpty { Text("No usage yet.").foregroundStyle(.secondary) }
                    ForEach(summary.people) { person in
                        DisclosureGroup {
                            ForEach(person.parts.sorted { $0.value > $1.value }, id: \.key) { part in
                                LabeledContent(part.key.capitalized, value: Admin.dollars(part.value))
                            }
                            LabeledContent("Calls", value: "\(person.calls)")
                            LabeledContent("Voice minutes", value: person.minutes.formatted(.number.precision(.fractionLength(1))))
                            LabeledContent("Last seen", value: person.lastDay)
                            if !person.build.isEmpty { LabeledContent("Build", value: person.build) }
                        } label: {
                            HStack {
                                Text(person.name)
                                Spacer()
                                Text(Admin.dollars(person.cost)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Feedback") {
                    if summary.feedback.isEmpty { Text("No feedback yet.").foregroundStyle(.secondary) }
                    ForEach(summary.feedback) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(Self.when(item.at)).font(.footnote).foregroundStyle(.secondary)
                            }
                            Text(item.feedback)
                            if let context = item.context, !context.isEmpty {
                                Text(context).font(.footnote).foregroundStyle(.secondary)
                            }
                            let extra = (item.warnings ?? []) + (item.settings ?? [])
                            if !extra.isEmpty {
                                Text(extra.joined(separator: " · ")).font(.caption).foregroundStyle(.tertiary)
                            }
                            if let app = item.app, !app.isEmpty { Text(app).font(.caption).foregroundStyle(.tertiary) }
                        }
                        .padding(.vertical, 2)
                    }
                }
            } else if problem == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .navigationTitle("Admin")
        .refreshable { await load() }
        .task(id: days) { await load() }
    }

    private func load() async {
        do {
            summary = try await Admin.load(days: days, token: token)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private static func date(_ day: String) -> Date {
        (try? Date(day + "T00:00:00Z", strategy: .iso8601)) ?? .distantPast
    }

    private static func when(_ at: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = parser.date(from: at) else { return at }
        return date.formatted(.relative(presentation: .named))
    }
}

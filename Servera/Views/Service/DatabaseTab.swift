import SwiftUI

/// The service panel's Database (DatabaseTab.tsx): Data to browse and edit, Query to ask, Health for
/// what the numbers mean. Everything runs inside the database's own container. The view chosen last
/// is kept for each database while the app runs.
struct DatabaseTab: View {
    let context: ServiceContext
    @Environment(Session.self) private var session
    @State private var model = DBServiceModel()
    @State private var view: DBTabView = .data

    var body: some View {
        Group {
            if let engine = model.support?.engine ?? dbEngine(template: context.service.template) {
                if !context.dbRunning {
                    ScreenMessage(title: "The database is not running", detail: "Deploy it, and its data shows here.")
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        #if os(macOS)
                        // Tabs.tsx: Data, Query and Health as segments at the left, 12 over the view.
                        DSSegmented(selection: $view, options: DBTabView.allCases.map { ($0, $0.rawValue) })
                            .fixedSize()
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("db-views")
                            .padding(.horizontal, 28)
                            .padding(.top, 16)
                            .padding(.bottom, 12)
                        #else
                        Picker("Database views", selection: $view) {
                            ForEach(DBTabView.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .padding(.horizontal, 20)
                        .padding(.bottom, 4)
                        .accessibilityIdentifier("db-views")
                        #endif
                        Group {
                            switch view {
                            case .data:
                                switch engine {
                                case "mongo": DBMongoData(context: context, canEdit: session.isAdmin)
                                case "redis": DBRedisData(context: context, canEdit: session.isAdmin)
                                default: DBTableData(context: context, canEdit: session.isAdmin)
                                }
                            case .query:
                                DBQueryView(context: context, engine: engine, canEdit: session.isAdmin)
                            case .health:
                                DBHealthView(context: context, engine: engine, canEdit: session.isAdmin)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                }
            } else if model.loaded {
                ScreenMessage(title: "This database cannot be browsed here", detail: "Use the console instead: servera connect.")
            } else {
                OldSkeletonRows(rows: 6).padding(20).frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .onChange(of: view) { DBMemory.setView(view.rawValue, for: context.service.id) }
        .task(id: context.service.id) {
            view = DBMemory.view(context.service.id).flatMap(DBTabView.init(rawValue:)) ?? .data
            await model.load(context)
        }
    }
}

enum DBTabView: String, CaseIterable, Identifiable {
    case data = "Data"
    case query = "Query"
    case health = "Health"

    var id: String { rawValue }
}

/// What a database speaks, from its template, until the service says it itself: MariaDB speaks
/// MySQL's protocol and Valkey Redis's.
func dbEngine(template: String?) -> String? {
    switch template {
    case "postgres": "postgres"
    case "mysql", "mariadb": "mysql"
    case "redis", "valkey": "redis"
    case "mongo": "mongo"
    default: nil
    }
}

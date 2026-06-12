import Foundation
import W1dgetCore

@MainActor
final class AppModel: ObservableObject {
    @Published var integrations: [AgentIntegration]
    @Published var trustPolicy = TrustPolicy()
    @Published var drafts: [WidgetDraft] = [
        WidgetDraft(
            id: "house-lights",
            name: "House Lights",
            summary: "Read-only smart-home status widget.",
            requestedPermissions: [.connector]
        ),
        WidgetDraft(
            id: "nearby-burger-kings",
            name: "Nearby Burger Kings",
            summary: "Map-like local places widget.",
            requestedPermissions: [.location, .networkDomain]
        )
    ]

    init() {
        self.integrations = AgentIntegrationCatalog.defaults()
    }
}

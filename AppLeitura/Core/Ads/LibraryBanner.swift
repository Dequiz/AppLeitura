import SwiftUI
import GoogleMobileAds
import UserMessagingPlatform

@Observable final class AdService {
    private(set) var ready = false
    private(set) var privacyOptions = false
    private var preparing = false
    private var started = false

    var unit: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "BannerIdentifier") as? String,
              id.hasPrefix("ca-app-pub-") else { return nil }
        #if !DEBUG
        if id.hasPrefix("ca-app-pub-3940256099942544") { return nil }
        #endif
        return id
    }

    func prepare(membership: Membership) async {
        guard membership.checked, !membership.premium, !preparing, !ready, unit != nil,
              NSClassFromString("XCTestCase") == nil else { return }
        preparing = true
        defer { preparing = false }
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
            try await ConsentForm.loadAndPresentIfRequired(from: nil)
            privacyOptions = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
            guard ConsentInformation.shared.canRequestAds, !membership.premium else { return }
            if !started {
                _ = await MobileAds.shared.start()
                started = true
            }
            ready = true
        } catch { ready = false }
    }

    func showPrivacyOptions() async {
        ready = false
        do {
            try await ConsentForm.presentPrivacyOptionsForm(from: nil)
            ready = ConsentInformation.shared.canRequestAds && started
        } catch { ready = false }
    }
}

struct LibraryBanner: UIViewRepresentable {
    let unit: String
    func makeUIView(context: Context) -> BannerView {
        let banner = BannerView(adSize: AdSizeBanner)
        banner.adUnitID = unit
        let request = Request()
        let extras = Extras()
        extras.additionalParameters = ["npa": "1"]
        request.register(extras)
        banner.load(request)
        return banner
    }
    func updateUIView(_ uiView: BannerView, context: Context) {}
}

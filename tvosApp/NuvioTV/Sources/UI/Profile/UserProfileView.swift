import SwiftUI
import Foundation
import UIKit

public struct UserProfileView: View {
    @StateObject private var viewModel: ProfileViewModel
    private let accountSyncError: String?
    private let onRetryAccountSync: (() -> Void)?
    private let onProfileCreated: (() -> Void)?
    @State private var showingAddProfile = false
    @State private var newProfileName = ""
    @State private var newProfilePin = ""
    @State private var newProfileAvatarId = ProfileAvatarCatalog.defaultId
    @State private var focusedColor = Color(hex: "#1E88E5")
    @State private var focusedBackgroundUrl: String? = nil
    @State private var focusedBackgroundId: String? = nil
    @FocusState private var focusedItem: String?

    private static let addProfileFocusId = "add_profile"
    private static let retryFocusId = "retry_account_sync"

    public init(
        viewModel: ProfileViewModel,
        accountSyncError: String? = nil,
        onRetryAccountSync: (() -> Void)? = nil,
        onProfileCreated: (() -> Void)? = nil
    ) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.accountSyncError = accountSyncError
        self.onRetryAccountSync = onRetryAccountSync
        self.onProfileCreated = onProfileCreated
    }

    public var body: some View {
        ZStack {
            ProfileBackground(
                targetColor: focusedColor,
                backgroundUrl: focusedBackgroundUrl,
                backgroundId: focusedBackgroundId
            )

            VStack(spacing: 0) {
                Spacer().frame(height: 162)

                Text(L10n.string("profile_selection_title", fallback: "Who's watching?"))
                    .font(.appFont(size: 62, weight: .bold))
                    .foregroundColor(.white)

                Spacer().frame(height: 14)

                Text(L10n.string("profile_selection_subtitle", fallback: "Select a profile to continue"))
                    .font(.appFont(size: 28, weight: .regular))
                    .foregroundColor(.white.opacity(0.6))

                if let profileCreationError = viewModel.profileCreationError {
                    Spacer().frame(height: 18)
                    Text(profileCreationError)
                        .font(.appFont(size: 20, weight: .regular))
                        .foregroundColor(.red.opacity(0.9))
                        .lineLimit(2)
                        .frame(maxWidth: 900)
                }

                if let accountSyncError, let onRetryAccountSync {
                    Spacer().frame(height: 18)
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(accountSyncError)
                                .font(.appFont(size: 20, weight: .regular))
                                .foregroundColor(.orange.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)

                            Text(L10n.string(
                                "profile_account_sync_compatibility_message",
                                fallback: "Update all Nuvio clients to their latest versions, then select Retry. Older clients cannot sync account data."
                            ))
                                .font(.appFont(size: 16, weight: .regular))
                                .foregroundColor(.white.opacity(0.72))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Button(L10n.string("common_retry", fallback: "Retry"), action: onRetryAccountSync)
                            .buttonStyle(.bordered)
                            .focused($focusedItem, equals: Self.retryFocusId)
                    }
                    .frame(maxWidth: 900)
                }

                Spacer()

                // Centered single row of profiles.
                HStack(alignment: .top, spacing: 56) {
                    ForEach(viewModel.profiles, id: \.id) { profile in
                        ProfileCard(
                            profile: profile,
                            isFocused: focusedItem == profile.id
                        ) {
                            handleProfileSelection(profile)
                        }
                        .focused($focusedItem, equals: profile.id)
                    }

                    if viewModel.canAddProfile {
                        AddProfileButton(
                            isFocused: focusedItem == Self.addProfileFocusId
                        ) {
                            showingAddProfile = true
                        }
                        .focused($focusedItem, equals: Self.addProfileFocusId)
                    }
                }
                .padding(.horizontal, 80)
                .frame(maxWidth: .infinity)
                .defaultFocusIfAvailable($focusedItem, initialFocusTarget())

                Spacer()

                Spacer().frame(height: 56)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .disabled(viewModel.isPinEntryVisible || showingAddProfile)

            if viewModel.isPinEntryVisible {
                ProfilePinView(viewModel: viewModel)
            }

            if showingAddProfile {
                AddProfileView(
                    isPresented: $showingAddProfile,
                    name: $newProfileName,
                    pin: $newProfilePin,
                    avatarId: $newProfileAvatarId
                ) {
                    viewModel.createProfile(
                        name: newProfileName,
                        pin: newProfilePin.isEmpty ? nil : newProfilePin,
                        avatarId: newProfileAvatarId,
                        onCreated: onProfileCreated
                    )
                    newProfileName = ""
                    newProfilePin = ""
                    newProfileAvatarId = ProfileAvatarCatalog.defaultId
                }
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: showingAddProfile)
        .onAppear {
            AvatarCatalogStore.shared.loadIfNeeded()
            ProfileBackgroundCatalogStore.shared.loadIfNeeded()
            if accountSyncError != nil, onRetryAccountSync != nil {
                focusRetryIfNeeded()
            } else if focusedItem == nil {
                focusedItem = initialFocusTarget()
            }
            updateFocusedColor(for: focusedItem ?? initialFocusTarget())
        }
        .onChange(of: focusedItem) { _, newFocus in
            updateFocusedColor(for: newFocus)
        }
        .onChange(of: accountSyncError) { _, _ in
            focusRetryIfNeeded()
        }
        .onChange(of: viewModel.profiles) { _, newProfiles in
            if focusedItem == Self.addProfileFocusId && !viewModel.canAddProfile {
                focusedItem = newProfiles.last?.id ?? newProfiles.first?.id
            }
            updateFocusedColor(for: focusedItem ?? initialFocusTarget())
        }
        .onReceive(AvatarCatalogStore.shared.$items) { _ in
            updateFocusedColor(for: focusedItem ?? initialFocusTarget())
        }
        .onReceive(ProfileBackgroundCatalogStore.shared.$items) { _ in
            updateFocusedColor(for: focusedItem ?? initialFocusTarget())
        }
        // Every profile's background is read from disk (or fetched once) up front, so the first
        // move of focus does not wait for it.
        .task(id: profileBackgroundSigningKey) {
            await ProfileBackgroundCatalogStore.shared.prepareImages(
                forBackgroundIds: viewModel.profiles.compactMap(\.profileBackgroundId)
            )
        }
    }

    private var profileBackgroundSigningKey: String {
        let ids = viewModel.profiles.compactMap(\.profileBackgroundId).sorted().joined(separator: ",")
        return "\(ids)|\(ProfileBackgroundCatalogStore.shared.items.count)"
    }

    private func initialFocusTarget() -> String? {
        if accountSyncError != nil, onRetryAccountSync != nil {
            return Self.retryFocusId
        }
        let activeOrLastId = viewModel.activeProfile?.id
            ?? viewModel.lastActiveProfileId
            ?? UserDefaults.standard.string(forKey: "nuvio.lastActiveProfileId")
        if let activeOrLastId, viewModel.profiles.contains(where: { $0.id == activeOrLastId }) {
            return activeOrLastId
        }
        return viewModel.profiles.first?.id
    }

    private func updateFocusedColor(for itemId: String?) {
        guard let itemId else {
            if let first = viewModel.profiles.first {
                focusedColor = Self.profileColor(for: first, in: viewModel.profiles)
                focusedBackgroundUrl = first.profileBackgroundUrl
                focusedBackgroundId = first.profileBackgroundId
            }
            return
        }
        if itemId == Self.addProfileFocusId {
            focusedColor = Color(hex: "#555555")
            focusedBackgroundUrl = nil
            focusedBackgroundId = nil
            return
        }
        if let profile = viewModel.profiles.first(where: { $0.id == itemId }) {
            focusedColor = Self.profileColor(for: profile, in: viewModel.profiles)
            focusedBackgroundUrl = profile.profileBackgroundUrl
            focusedBackgroundId = profile.profileBackgroundId
        }
    }

    static func profileColor(for profile: Profile, in profiles: [Profile]) -> Color {
        if let item = AvatarCatalogStore.shared.item(for: profile.avatarId),
           let bgHex = item.bgColor, !bgHex.isEmpty {
            return Color(hex: bgHex)
        }
        let palette = [
            Color(hex: "#1E88E5"),
            Color(hex: "#E53935"),
            Color(hex: "#43A047"),
            Color(hex: "#FB8C00"),
            Color(hex: "#8E24AA"),
            Color(hex: "#00ACC1")
        ]
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            return palette[idx % palette.count]
        }
        return Color(hex: "#1E88E5")
    }

    private func focusRetryIfNeeded() {
        guard accountSyncError != nil, onRetryAccountSync != nil else { return }
        // The profile cards are the only other focusable controls on this
        // screen. Explicitly target Retry when the account bootstrap fails so
        // the Siri Remote can activate recovery even when the cards are empty.
        DispatchQueue.main.async {
            focusedItem = Self.retryFocusId
        }
    }

    private func handleProfileSelection(_ profile: Profile) {
        viewModel.requestSwitch(to: profile)
    }
}

/// Dynamic background matching Android TV and Compose: shifts color based on the focused profile
/// using 4 dynamic radial mesh gradient patches, dual blended wash gradients, and optional
/// contributor animated GIF or custom image backdrops with contrast vignette overlay.
struct ProfileBackground: View {
    var targetColor: Color = Color(hex: "#1E88E5")
    var backgroundUrl: String? = nil
    var backgroundId: String? = nil
    /// Observed so a catalog background appears once its signed address arrives.
    @ObservedObject private var catalog = ProfileBackgroundCatalogStore.shared
    /// The image on screen, kept under the next one until that one has loaded and faded in.
    @State private var settledImage: Image?
    /// A catalog background, shown from the image store. It stays until the next one is ready,
    /// so one image fades straight into the next.
    @State private var storedImage: ShownImage?
    /// The previous stored image, at full strength under the next one while that one fades in:
    /// two images fading at once would let the plain gradient show through halfway.
    @State private var storedUnderlay: ShownImage?

    private struct ShownImage: Equatable {
        let name: String
        let image: UIImage
    }

    init(targetColor: Color = Color(hex: "#1E88E5"), backgroundUrl: String? = nil, backgroundId: String? = nil) {
        self.targetColor = targetColor
        self.backgroundUrl = backgroundUrl
        self.backgroundId = backgroundId
        // Already in memory: shown in the first frame, without a fade.
        let store = ProfileBackgroundCatalogStore.shared
        if let item = store.storedImageItem(backgroundUrl: backgroundUrl, backgroundId: backgroundId),
           let name = ProfileBackgroundImageFiles.fileName(for: item),
           let image = store.cachedImage(for: item) {
            _storedImage = State(initialValue: ShownImage(name: name, image: image))
        }
    }

    private var storedItem: ProfileBackgroundCatalogItem? {
        catalog.storedImageItem(backgroundUrl: backgroundUrl, backgroundId: backgroundId)
    }

    private var storedItemKey: String {
        storedItem.flatMap(ProfileBackgroundImageFiles.fileName(for:)) ?? ""
    }

    private static let background = Color(hex: "#0D0D0F")
    private static let backgroundElevated = Color(hex: "#1A1A1E")

    private var effectiveURL: URL? {
        catalog.effectiveBackgroundURL(
            backgroundUrl: backgroundUrl,
            backgroundId: backgroundId
        )
    }

    private var isGIF: Bool {
        guard let url = effectiveURL else { return false }
        let ext = url.pathExtension.lowercased()
        if ext == "gif" { return true }
        if let query = url.query?.lowercased(),
           query.contains("format=gif") || query.contains("image/gif") {
            return true
        }
        return false
    }

    var body: some View {
        let gradientTop = Self.backgroundElevated.lerp(to: targetColor, fraction: 0.30)
        let gradientMid = Self.background.lerp(to: targetColor, fraction: 0.14)
        let halfFadeStrong = targetColor.opacity(0.26)
        let halfFadeSoft = targetColor.opacity(0.08)

        ZStack {
            // Base layer: deep dark background
            Self.background

            // 4-point dynamic radial mesh gradient patches reacting to profile targetColor
            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height

                ZStack {
                    // Top-leading primary radial patch
                    RadialGradient(
                        colors: [targetColor.opacity(0.36), targetColor.opacity(0.12), .clear],
                        center: .topLeading,
                        startRadius: 20,
                        endRadius: max(w, h) * 0.72
                    )

                    // Top-trailing accent radial patch
                    RadialGradient(
                        colors: [targetColor.opacity(0.20), .clear],
                        center: .topTrailing,
                        startRadius: 10,
                        endRadius: max(w, h) * 0.55
                    )

                    // Bottom-leading soft radial glow
                    RadialGradient(
                        colors: [targetColor.opacity(0.15), .clear],
                        center: .bottomLeading,
                        startRadius: 20,
                        endRadius: max(w, h) * 0.65
                    )

                    // Bottom-trailing ambient depth patch
                    RadialGradient(
                        colors: [Self.backgroundElevated.opacity(0.85), .clear],
                        center: .bottomTrailing,
                        startRadius: 40,
                        endRadius: max(w, h) * 0.80
                    )
                }
            }

            // Android TV dual blended directional wash gradients
            LinearGradient(
                stops: [
                    .init(color: gradientTop, location: 0.0),
                    .init(color: gradientMid, location: 0.42),
                    .init(color: Self.background, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                stops: [
                    .init(color: halfFadeStrong, location: 0.0),
                    .init(color: halfFadeSoft, location: 0.45),
                    .init(color: .clear, location: 0.72),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Catalog background from the image store
            if let storedImage {
                if let storedUnderlay {
                    Image(uiImage: storedUnderlay.image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .transition(.identity)
                }

                Image(uiImage: storedImage.image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .id(storedImage.name)
                    .transition(.opacity)

                backdropScrim
            } else if storedItem == nil, let url = effectiveURL {
                // Contributor animated GIF or custom backdrop overlay
                // The previous background stays under the next one while it loads, so one image
                // fades straight into the next instead of through the plain gradient.
                if !isGIF, let settledImage {
                    settledImage
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                }

                Group {
                    if isGIF {
                        AnimatedRemoteGIFView(
                            urlString: url.absoluteString,
                            contentMode: .scaleAspectFill,
                            maxPixelSize: 1920
                        )
                    } else {
                        // The downloaded image fades in rather than popping over the gradient.
                        AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.45))) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .transition(.opacity)
                                    .task {
                                        // Becomes the underlay only once its own fade-in is over;
                                        // cancelled if focus moves on first.
                                        try? await Task.sleep(nanoseconds: 500_000_000)
                                        guard !Task.isCancelled else { return }
                                        settledImage = image
                                    }
                            default:
                                Color.clear
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                // A new address is a new image: the old one fades out while the new one fades in,
                // instead of the image being swapped in place and cleared at once.
                .id(url)
                .transition(.opacity)

                backdropScrim
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.45), value: effectiveURL)
        .animation(.easeInOut(duration: 0.45), value: storedImage)
        .animation(.easeInOut(duration: 0.52), value: targetColor)
        // Re-asked when the catalog arrives after the view, or the id changes; a signed address
        // that is still valid is not requested again.
        .onChange(of: effectiveURL) { _, url in
            // No background (or a GIF) next: nothing to keep under it.
            if url == nil || isGIF { settledImage = nil }
        }
        .task(id: "\(backgroundId ?? "")|\(catalog.items.count)") {
            // Only a background shown by address (a catalog GIF) needs a signed address here.
            guard storedItem == nil else { return }
            await catalog.ensureSignedURL(for: backgroundId)
        }
        .task(id: storedItemKey) {
            guard let item = storedItem, let name = ProfileBackgroundImageFiles.fileName(for: item) else {
                // No background next: the image fades out over the plain gradient.
                storedUnderlay = nil
                storedImage = nil
                return
            }
            guard storedImage?.name != name else { return }
            let image: UIImage?
            if let cached = catalog.cachedImage(for: item) {
                image = cached
            } else {
                image = await catalog.image(for: item)
            }
            guard !Task.isCancelled else { return }
            storedUnderlay = image == nil ? nil : storedImage
            storedImage = image.map { ShownImage(name: name, image: $0) }
            // Once the fade is over, the new image is the one to keep underneath.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            storedUnderlay = nil
        }
    }

    /// Contrast-protecting scrim and vignette over a background image.
    @ViewBuilder
    private var backdropScrim: some View {
        Color.black.opacity(0.48)

        LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0.65), location: 0.0),
                .init(color: .clear, location: 0.28),
                .init(color: .clear, location: 0.72),
                .init(color: Color.black.opacity(0.78), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

fileprivate extension Color {
    func lerp(to target: Color, fraction: CGFloat) -> Color {
        let clamped = max(0, min(1, fraction))
        let c1 = UIColor(self)
        let c2 = UIColor(target)

        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0

        guard c1.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              c2.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else {
            return fraction > 0.5 ? target : self
        }

        return Color(
            red: Double(r1 + clamped * (r2 - r1)),
            green: Double(g1 + clamped * (g2 - g1)),
            blue: Double(b1 + clamped * (b2 - b1)),
            opacity: Double(a1 + clamped * (a2 - a1))
        )
    }
}

struct ProfileCard: View {
    let profile: Profile
    let isFocused: Bool
    let action: () -> Void

    private let avatarSize: CGFloat = 180

    var body: some View {
        Button(action: action) {
            VStack(spacing: 18) {
                ProfileAvatarView(
                    avatarId: profile.avatarId,
                    size: avatarSize,
                    isFocused: isFocused
                )
                .overlay(alignment: .bottomTrailing) { badge }

                VStack(spacing: 4) {
                    Text(profile.name)
                        .font(.appFont(size: 28, weight: .bold))
                        .foregroundColor(isFocused ? .white : Color.white.opacity(0.6))
                        .lineLimit(1)

                    if profile.isAdmin {
                        Text(L10n.string("profile_selection_primary_badge", fallback: "PRIMARY"))
                            .font(.appFont(size: 16, weight: .bold))
                            .tracking(1.5)
                            .foregroundColor(ProfileAvatarStyle.accent)
                    }
                }
            }
            .scaleEffect(isFocused ? 1.12 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isFocused)
        }
        .buttonStyle(ProfilePlainButtonStyle())
        .focusEffectDisabled() // suppress tvOS default white halo; we draw our own ring
    }

    @ViewBuilder private var badge: some View {
        if profile.isAdmin {
            Image(systemName: "star.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(.white)
                .padding(11)
                .background(Circle().fill(ProfileAvatarStyle.accent))
                .offset(x: 4, y: 4)
        } else if profile.isPinProtected {
            Image(systemName: "lock.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(.white)
                .padding(12)
                .background(Circle().fill(Color.black.opacity(0.8)))
                .offset(x: 2, y: 2)
        }
    }
}

struct AddProfileButton: View {
    let isFocused: Bool
    let action: () -> Void

    private let avatarSize: CGFloat = 180

    var body: some View {
        Button(action: action) {
            VStack(spacing: 18) {
                Circle()
                    .fill(Color.white.opacity(isFocused ? 0.16 : 0.06))
                    .frame(width: avatarSize, height: avatarSize)
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: 62, weight: .light))
                            .foregroundColor(isFocused ? .white : Color.white.opacity(0.55))
                    )
                    .overlay(
                        Circle()
                            .stroke(isFocused ? AppFocusOutline.color : Color.white.opacity(0.3),
                                    lineWidth: isFocused ? AppFocusOutline.width : 2)
                    )

                Text(L10n.string("profile_add", fallback: "Add Profile"))
                    .font(.appFont(size: 28, weight: .bold))
                    .foregroundColor(isFocused ? .white : Color.white.opacity(0.6))
            }
            .scaleEffect(isFocused ? 1.12 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isFocused)
        }
        .buttonStyle(ProfilePlainButtonStyle())
        .focusEffectDisabled() // suppress tvOS default white halo; we draw our own ring
    }
}

/// Renders only the button's label so tvOS doesn't draw its default focused
/// platter -- the avatar's own scale + white ring is the sole focus visual.
private struct ProfilePlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

// MARK: - Synced avatar catalog (mirrors the Android TV avatar system)

/// One avatar from the account's shared catalog (`get_avatar_catalog`). The
/// `id` is the server row referenced by `profiles.avatar_id`, so storing it
/// keeps profile pushes within the `fk_profiles_avatar_id` foreign key.
struct AvatarCatalogItem: Identifiable, Codable {
    let id: String
    let displayName: String
    let storagePath: String
    let category: String
    let sortOrder: Int
    let bgColor: String?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case storagePath = "storage_path"
        case category
        case sortOrder = "sort_order"
        case bgColor = "bg_color"
    }

    var imageURL: URL? {
        let path = storagePath.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !path.isEmpty else { return nil }
        return URL(string: "\(AuthConfig.normalizedAPIBaseURL)/storage/v1/object/public/avatars/\(path)")
    }

    /// Circle fill shown behind the (transparent-PNG) face while it loads and
    /// around its edges — the catalog ships a per-avatar accent color.
    var backgroundColor: Color {
        guard let bgColor, !bgColor.isEmpty else { return Color(red: 0.12, green: 0.30, blue: 0.55) }
        return Color(hex: bgColor)
    }
}

/// Fetches the shared avatar catalog and caches it. Loads with the publishable
/// key (no user session required), so avatars render on who's-watching even
/// before the account sync runs. Backed by a shared singleton so every avatar
/// surface resolves the same images.
///
/// The catalog is also persisted between launches. It is small, static
/// metadata, and without it a cold launch has no way to draw the active
/// profile's avatar until a network round-trip finishes — which is invisible on
/// who's-watching (the picker waits there anyway) but obvious when
/// auto-select-last goes straight to Home and the sidebar shows the fallback
/// person glyph.
@MainActor
final class AvatarCatalogStore: ObservableObject {
    static let shared = AvatarCatalogStore()

    @Published private(set) var items: [AvatarCatalogItem] = []
    private var byId: [String: AvatarCatalogItem] = [:]
    private var isLoading = false
    private var hasLoaded = false
    private var attempts = 0

    /// Shared (not profile-scoped): the catalog is account-wide and identical
    /// for every profile on the device.
    private static let cacheKey = "nuvio.tv.avatarCatalog.v1"
    private static let storageDirectoryName = "avatarCatalog"
    /// A cold launch competing with the account pull can be rate limited, and
    /// one silent failure used to mean no avatar for the rest of the session.
    private static let maxAttempts = 4

    private init() {
        hydrateFromCache()
    }

    private func hydrateFromCache() {
        let data: Data? = {
            if let fileData = LargePayloadStore.read(key: Self.cacheKey, directory: Self.storageDirectoryName) {
                return fileData
            }
            guard let legacy = UserDefaults.standard.data(forKey: Self.cacheKey) else { return nil }
            if LargePayloadStore.write(legacy, key: Self.cacheKey, directory: Self.storageDirectoryName) {
                UserDefaults.standard.removeObject(forKey: Self.cacheKey)
            }
            return legacy
        }()
        guard let data,
              let cached = try? JSONDecoder().decode([AvatarCatalogItem].self, from: data),
              !cached.isEmpty else { return }
        apply(cached)
    }

    func loadIfNeeded() {
        guard !hasLoaded, !isLoading, AuthConfig.isConfigured else { return }
        isLoading = true
        Task { await load() }
    }

    private func apply(_ catalog: [AvatarCatalogItem]) {
        let sorted = catalog.sorted { $0.sortOrder < $1.sortOrder }
        items = sorted
        byId = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func load() async {
        defer { isLoading = false }
        attempts += 1
        guard let url = URL(string: "\(AuthConfig.normalizedAPIBaseURL)/rest/v1/rpc/get_avatar_catalog") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(AuthConfig.apiKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(AuthConfig.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data("{}".utf8)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                scheduleRetry()
                return
            }
            let decoded = try JSONDecoder().decode([AvatarCatalogItem].self, from: data)
            apply(decoded)
            hasLoaded = true
            if let encoded = try? JSONEncoder().encode(items) {
                if LargePayloadStore.write(encoded, key: Self.cacheKey, directory: Self.storageDirectoryName) {
                    UserDefaults.standard.removeObject(forKey: Self.cacheKey)
                }
            }
        } catch {
            scheduleRetry()
        }
    }

    /// Retries a failed fetch with a widening delay. A cold launch fires the
    /// account pull, the Home catalogs and this within the same second, and the
    /// backend answers the loser with 429 — which is worth waiting out rather
    /// than leaving the profile without its picture until the app restarts.
    private func scheduleRetry() {
        guard attempts < Self.maxAttempts else {
            return
        }
        let delay = Double(attempts) * 2
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !self.hasLoaded else { return }
            self.isLoading = true
            await self.load()
        }
    }

    func item(for id: String?) -> AvatarCatalogItem? {
        guard let id, !id.isEmpty else { return nil }
        return byId[id]
    }

    /// Resolves both catalog ids and custom avatar URLs configured in the web
    /// panel. Custom URLs are stored directly in `avatarId`, so they are not
    /// present in `byId` and need to bypass the catalog lookup.
    func imageURL(for id: String?) -> URL? {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }
        if let catalogURL = item(for: id)?.imageURL {
            return catalogURL
        }
        guard let url = URL(string: id),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        return url
    }

    /// Categories shown as picker tabs: "All" first, then the marquee ones the
    /// Android app pins, then any remaining categories alphabetically.
    private static let pinnedCategories = ["anime", "animation", "tv", "movie", "gaming"]

    var categories: [String] {
        var seen = Set<String>()
        let ordered = items.map { $0.category.lowercased() }.filter { seen.insert($0).inserted }
        let pinned = Self.pinnedCategories.filter { ordered.contains($0) }
        let rest = ordered.filter { !Self.pinnedCategories.contains($0) }.sorted()
        return ["all"] + pinned + rest
    }

    func items(in category: String) -> [AvatarCatalogItem] {
        guard category != "all" else { return items }
        return items.filter { $0.category.caseInsensitiveCompare(category) == .orderedSame }
    }
}

/// Minimal shim kept so the tvOS tab bar (which can only show a system image,
/// not a remote avatar) and the "no avatar chosen" default keep compiling.
enum ProfileAvatarCatalog {
    /// Empty means "no avatar chosen yet" — the profile renders the brand
    /// gradient fallback until one is picked from the synced catalog. An empty
    /// id also pushes as a null `avatar_id`, staying within the FK constraint.
    static let defaultId = ""

    static func symbolName(for id: String?) -> String { "person.crop.circle" }
}

/// In-memory and persistent disk cache for avatar images matching Android's Glide/Coil behavior.
/// Eliminates CPU decoding spikes, redundant network queries, and socket allocations on screen appearance.
@MainActor
final class ProfileAvatarCache {
    static let shared = ProfileAvatarCache()
    nonisolated private static let tracker = NSCacheMemoryTracker(maxCost: 64 * 1024 * 1024)

    nonisolated static func telemetryMetrics() -> (count: Int, totalBytes: Int, maxCost: Int) {
        tracker.metrics()
    }

    private let cache = NSCache<NSURL, UIImage>()
    private let diskCacheDirectory: URL

    private init() {
        cache.countLimit = 200
        cache.totalCostLimit = Self.tracker.maxCost
        cache.delegate = Self.tracker
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        diskCacheDirectory = caches.appendingPathComponent("ProfileAvatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskCacheDirectory, withIntermediateDirectories: true)
    }

    private func diskFileURL(for url: URL) -> URL {
        let safeName = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? UUID().uuidString
        return diskCacheDirectory.appendingPathComponent(safeName)
    }

    func image(for url: URL) -> UIImage? {
        if let memory = cache.object(forKey: url as NSURL) {
            return memory
        }
        let diskURL = diskFileURL(for: url)
        if let data = try? Data(contentsOf: diskURL),
           let image = UIImage(data: data) {
            let cost = image.decodedByteCost
            cache.setObject(image, forKey: url as NSURL, cost: cost)
            Self.tracker.recordInsertion(cost: cost)
            return image
        }
        return nil
    }

    func setImage(_ image: UIImage, for url: URL) {
        let cost = image.decodedByteCost
        cache.setObject(image, forKey: url as NSURL, cost: cost)
        Self.tracker.recordInsertion(cost: cost)
        let diskURL = diskFileURL(for: url)
        if let data = image.pngData() {
            try? data.write(to: diskURL, options: .atomic)
        }
    }

    func fetchImage(for url: URL) async -> UIImage? {
        if let memory = cache.object(forKey: url as NSURL) {
            return memory
        }
        let diskURL = diskFileURL(for: url)
        if let diskData = try? Data(contentsOf: diskURL),
           let diskImage = UIImage(data: diskData) {
            let cost = diskImage.decodedByteCost
            cache.setObject(diskImage, forKey: url as NSURL, cost: cost)
            Self.tracker.recordInsertion(cost: cost)
            return diskImage
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let decoded = UIImage(data: data) else {
            return nil
        }
        let cost = decoded.decodedByteCost
        cache.setObject(decoded, forKey: url as NSURL, cost: cost)
        Self.tracker.recordInsertion(cost: cost)
        try? data.write(to: diskURL, options: .atomic)
        return decoded
    }
}

/// Renders a profile's avatar: the synced catalog image over its accent color,
/// a custom web image, or the brand gradient when no avatar is set.
struct ProfileAvatarView: View {
    let avatarId: String
    var size: CGFloat
    var isFocused: Bool = false
    var showsFocusOutline: Bool = true

    @ObservedObject private var catalog = AvatarCatalogStore.shared
    @State private var loadedImage: UIImage? = nil

    var body: some View {
        let catalogItem = catalog.item(for: avatarId)
        let imageURL = catalog.imageURL(for: avatarId)

        ZStack {
            if let catalogItem {
                Circle().fill(catalogItem.backgroundColor)
            } else {
                Circle().fill(
                    LinearGradient(
                        colors: [Color(red: 0.98, green: 0.45, blue: 0.78),
                                 Color(red: 0.44, green: 0.32, blue: 0.94)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }

            if let displayImage = currentImage(for: imageURL) {
                Image(uiImage: displayImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if catalogItem == nil && imageURL == nil {
                Image(systemName: "sparkles")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.18), radius: 5, x: 0, y: 3)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .stroke(
                    (isFocused && showsFocusOutline) ? AppFocusOutline.color : Color.white.opacity(0.28),
                    lineWidth: (isFocused && showsFocusOutline) ? AppFocusOutline.width : 1
                )
        )
        .shadow(color: .black.opacity(0.24), radius: isFocused ? 24 : 10, x: 0, y: 8)
        .task(id: imageURL) {
            guard let imageURL else { return }
            if let img = await ProfileAvatarCache.shared.fetchImage(for: imageURL) {
                self.loadedImage = img
            }
        }
    }

    private func currentImage(for url: URL?) -> UIImage? {
        guard let url else { return nil }
        if let hit = ProfileAvatarCache.shared.image(for: url) {
            return hit
        }
        return loadedImage
    }
}

/// Stable accent used by the primary-profile star / label.
enum ProfileAvatarStyle {
    static let accent = Color(red: 0.98, green: 0.67, blue: 0.12) // primary star / label
}

struct AddProfileView: View {
    @Binding var isPresented: Bool
    @Binding var name: String
    @Binding var pin: String
    @Binding var avatarId: String
    var onSave: () -> Void

    @FocusState private var focusedField: Field?
    @State private var showingPinSheet = false

    fileprivate enum Field {
        case name
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (pin.isEmpty || pin.count == 4)
    }

    var body: some View {
        ZStack {
            ProfileBackground()
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.string("profile_add", fallback: "Add Profile"))
                            .font(.system(size: 42, weight: .bold))
                            .foregroundColor(.white)

                        Text(L10n.string(
                            "profile_create_for_another_viewer",
                            fallback: "Create a profile for another viewer"
                        ))
                            .font(.system(size: 22, weight: .medium))
                            .foregroundColor(.white.opacity(0.62))
                    }

                    Spacer()

                    ProfileAvatarView(avatarId: avatarId, size: 112)
                }

                VStack(alignment: .leading, spacing: 14) {
                    Text(L10n.string("profile_info", fallback: "Profile Info"))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white.opacity(0.62))

                    HStack(spacing: 18) {
                        AddProfileTextField(
                            placeholder: L10n.string("library_list_name_label", fallback: "Name"),
                            text: $name,
                            focusedField: $focusedField,
                            field: .name
                        )

                        AddProfilePinButton(pinIsSet: !pin.isEmpty) {
                            showingPinSheet = true
                        }
                    }
                }

                Text(L10n.string("profile_avatar_title", fallback: "Avatar"))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.white.opacity(0.62))

                AvatarPickerGrid(selectedAvatarId: $avatarId, scrollsGrid: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                HStack(spacing: 16) {
                    ProfileAvatarPickerButton(title: L10n.string("profile_cancel", fallback: "Cancel"), systemImage: "xmark") {
                        isPresented = false
                    }

                    ProfileAvatarPickerButton(
                        title: L10n.string("profile_save", fallback: "Save"),
                        systemImage: "checkmark",
                        prominent: true,
                        disabled: !canSave
                    ) {
                        onSave()
                        isPresented = false
                    }
                }
            }
            .padding(.horizontal, 84)
            .padding(.vertical, 62)
            .frame(maxWidth: 1180, maxHeight: .infinity)
            .disabled(showingPinSheet)

            if showingPinSheet {
                ProfilePinManagementView(
                    mode: .enable,
                    profileName: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "this profile"
                        : name.trimmingCharacters(in: .whitespacesAndNewlines),
                    onVerify: { _ in true },
                    onSave: { newPin, _ in
                        pin = newPin ?? ""
                        return true
                    },
                    onDismiss: {
                        showingPinSheet = false
                    }
                )
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: showingPinSheet)
        .onExitCommand(perform: handleExitCommand)
        .onAppear {
            DispatchQueue.main.async { focusedField = .name }
        }
    }

    private func handleExitCommand() {
        if showingPinSheet {
            showingPinSheet = false
        } else {
            isPresented = false
        }
    }
}

private struct AddProfileTextField: View {
    let placeholder: String
    @Binding var text: String
    var focusedField: FocusState<AddProfileView.Field?>.Binding
    let field: AddProfileView.Field

    @State private var isEditing = false

    var body: some View {
        Button {
            isEditing = true
        } label: {
            SettingsGlassTextField(
                text: $text,
                placeholder: placeholder,
                focused: focusedField.wrappedValue == field,
                isEditing: $isEditing,
                fieldWidth: 490,
                centerDisplayText: true
            )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focused(focusedField, equals: field)
        .focusEffectDisabledIfAvailable()
    }
}

private struct AddProfilePinButton: View {
    let pinIsSet: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            Label(
                pinIsSet ? "PIN Set" : "Set PIN (Optional)",
                systemImage: pinIsSet ? "lock.fill" : "lock"
            )
            .font(.system(size: 20, weight: .semibold))
            .foregroundColor(.white.opacity(pinIsSet ? 1 : 0.62))
            .frame(width: 490, height: 48)
            .modifier(GlassCapsule(focused: isFocused))
        }
        .buttonStyle(PosterCardButtonStyle())
        .focused($isFocused)
        .focusEffectDisabledIfAvailable()
    }
}

/// Category-tabbed grid of the synced avatar catalog, matching the Android TV
/// avatar picker. Selecting an item stores its server id in `selectedAvatarId`.
struct AvatarPickerGrid: View {
    @Binding var selectedAvatarId: String
    var onSelectAvatar: ((String) -> Void)? = nil
    var scrollsGrid = false

    @ObservedObject private var catalog = AvatarCatalogStore.shared
    @State private var selectedCategory = "all"

    private let columns = [GridItem(.adaptive(minimum: 118, maximum: 118), spacing: 18)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if catalog.items.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().tint(.white)
                    Spacer()
                }
                .padding(.vertical, 24)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(catalog.categories, id: \.self) { category in
                            AvatarCategoryTab(
                                label: categoryLabel(category),
                                isSelected: selectedCategory == category
                            ) {
                                selectedCategory = category
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                }

                grid
            }
        }
        .onAppear { catalog.loadIfNeeded() }
    }

    @ViewBuilder
    private var grid: some View {
        if scrollsGrid {
            ScrollView {
                gridContent
                    .padding(.vertical, 6)
            }
        } else {
            gridContent
        }
    }

    private var gridContent: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            ForEach(catalog.items(in: selectedCategory)) { avatar in
                AvatarGridCell(
                    avatar: avatar,
                    isSelected: avatar.id == selectedAvatarId
                ) {
                    selectedAvatarId = avatar.id
                    onSelectAvatar?(avatar.id)
                }
            }
        }
    }

    private func categoryLabel(_ category: String) -> String {
        category == "all" ? "All" : category.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

private struct AvatarCategoryTab: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(isSelected || isFocused ? .black : .white.opacity(0.68))
                .padding(.horizontal, 20)
                .frame(height: 44)
                .loginGlassCapsule(highlighted: isSelected || isFocused)
        }
        .buttonStyle(PosterCardButtonStyle())
        .focused($isFocused)
        .focusEffectDisabledIfAvailable()
        .scaleEffect(isFocused ? 1.05 : 1)
        .animation(.easeOut(duration: 0.12), value: isFocused)
    }
}

private struct AvatarGridCell: View {
    let avatar: AvatarCatalogItem
    let isSelected: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(avatar.backgroundColor)
                    AsyncImage(url: avatar.imageURL) { phase in
                        if let image = phase.image {
                            image.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Color.clear
                        }
                    }
                }
                .frame(width: 96, height: 96)
                .clipShape(Circle())
                .overlay(
                    Circle().stroke(
                        isSelected || isFocused ? Color.white : Color.white.opacity(0.12),
                        lineWidth: isFocused ? AppFocusOutline.width : (isSelected ? 3 : 1)
                    )
                )
                .scaleEffect(isFocused ? 1.1 : 1)
                .animation(.easeInOut(duration: 0.15), value: isFocused)

                Text(avatar.displayName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white.opacity(isFocused ? 1 : 0.7))
                    .lineLimit(1)
            }
            .frame(width: 118)
        }
        .buttonStyle(PosterCardButtonStyle())
        .focused($isFocused)
        .focusEffectDisabledIfAvailable()
    }
}

struct ProfileAvatarPickerSheet: View {
    @Binding var isPresented: Bool
    let title: String
    @State private var selectedAvatarId: String
    @State private var customAvatarURL: String
    @State private var isEditingCustomAvatarURL = false
    @FocusState private var isCustomAvatarFieldFocused: Bool
    let onSave: (String) -> Void

    init(isPresented: Binding<Bool>, title: String, selectedAvatarId: String, onSave: @escaping (String) -> Void) {
        _isPresented = isPresented
        self.title = title
        _selectedAvatarId = State(initialValue: selectedAvatarId)
        _customAvatarURL = State(initialValue: Self.validCustomAvatarURL(selectedAvatarId) ?? "")
        self.onSave = onSave
    }

    var body: some View {
        ZStack {
            ProfileBackground()
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.string("profile_choose_avatar", fallback: "Choose Avatar"))
                            .font(.system(size: 42, weight: .bold))
                            .foregroundColor(.white)

                        Text(title)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundColor(.white.opacity(0.62))
                    }

                    Spacer()

                    ProfileAvatarView(avatarId: selectedAvatarId, size: 112)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.string("profile_custom_avatar_url_title", fallback: "Custom Avatar URL"))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white.opacity(0.72))

                    Button {
                        isEditingCustomAvatarURL = true
                    } label: {
                        SettingsGlassTextField(
                            text: $customAvatarURL,
                            placeholder: "https://example.com/avatar.jpg",
                            focused: isCustomAvatarFieldFocused,
                            isEditing: $isEditingCustomAvatarURL,
                            fieldWidth: 760,
                            onCommit: applyCustomAvatarURL
                        )
                    }
                    .buttonStyle(ProfilePlainButtonStyle())
                    .focused($isCustomAvatarFieldFocused)
                    .focusEffectDisabledIfAvailable()

                    Text(L10n.string(
                        "profile_custom_avatar_url_hint",
                        fallback: "Paste a direct image link, or choose an avatar below."
                    ))
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.white.opacity(0.48))
                }

                AvatarPickerGrid(
                    selectedAvatarId: $selectedAvatarId,
                    onSelectAvatar: { _ in customAvatarURL = "" },
                    scrollsGrid: true
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                HStack(spacing: 16) {
                    ProfileAvatarPickerButton(title: L10n.string("profile_cancel", fallback: "Cancel"), systemImage: "xmark") {
                        isPresented = false
                    }

                    ProfileAvatarPickerButton(
                        title: L10n.string("profile_save", fallback: "Save"),
                        systemImage: "checkmark",
                        prominent: true,
                        disabled: avatarToSave == nil
                    ) {
                        guard let avatarToSave else { return }
                        onSave(avatarToSave)
                        isPresented = false
                    }
                }
            }
            .padding(.horizontal, 84)
            .padding(.vertical, 62)
            .frame(maxWidth: 1180, maxHeight: .infinity)
        }
    }

    private var avatarToSave: String? {
        let customURL = customAvatarURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customURL.isEmpty {
            return Self.validCustomAvatarURL(customURL)
        }
        return selectedAvatarId.isEmpty ? nil : selectedAvatarId
    }

    private func applyCustomAvatarURL() {
        guard let customURL = Self.validCustomAvatarURL(customAvatarURL) else { return }
        customAvatarURL = customURL
        selectedAvatarId = customURL
        isEditingCustomAvatarURL = false
    }

    private static func validCustomAvatarURL(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        return trimmed
    }
}

private struct ProfileAvatarPickerButton: View {
    let title: String
    let systemImage: String
    var prominent: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(foreground)
                .padding(.horizontal, 28)
                .frame(height: 58)
                .frame(minWidth: 190)
                .loginGlassCapsule(highlighted: isFocused, prominent: prominent)
                .opacity(disabled ? 0.5 : 1)
                .scaleEffect(isFocused && !disabled ? 1.03 : 1)
        }
        .buttonStyle(PosterCardButtonStyle())
        .disabled(disabled)
        .focused($isFocused)
        .focusEffectDisabledIfAvailable()
        .animation(.easeOut(duration: 0.12), value: isFocused)
    }

    private var foreground: Color {
        if isFocused { return .black }
        return prominent ? .black : .white
    }
}

// MARK: - Synced profile background catalog (supporter / contributor backgrounds)

struct ProfileBackgroundCatalogItem: Identifiable, Codable, Equatable {
    let id: String
    let displayName: String
    let storagePath: String
    let portraitStoragePath: String?
    let assetVersion: Int

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case storagePath = "storage_path"
        case portraitStoragePath = "portrait_storage_path"
        case assetVersion = "asset_version"
    }

    /// The object's path in the bucket, nil when the catalog gives none.
    var objectPath: String? {
        let path = storagePath.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return path.isEmpty ? nil : path
    }
}

/// Backgrounds live in a private storage bucket: its public address answers "Bucket not found",
/// so each image is shown through a short-lived signed address that the signed-in session asks
/// for. Signed addresses are kept in memory only, until shortly before they expire.
enum ProfileBackgroundSigning {
    static let bucket = "membership-profile-backgrounds"
    /// How long the server makes each signed address valid.
    static let lifetime: TimeInterval = 60 * 60
    /// A signed address is no longer handed out this close to its expiry.
    static let expiryMargin: TimeInterval = 60

    /// `POST <api>/storage/v1/object/sign/<bucket>/<path>`, body `{"expiresIn": lifetime}`.
    static func signRequestURL(apiBase: String, path: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "\(apiBase)/storage/v1/object/sign/\(bucket)/\(encoded)")
    }

    static var requestBody: Data { Data("{\"expiresIn\":\(Int(lifetime))}".utf8) }

    /// The image address from a sign response. The server answers `{"signedURL": "/object/sign/…?token=…"}`,
    /// relative to `<api>/storage/v1`.
    static func signedImageURL(apiBase: String, responseData: Data) -> URL? {
        guard let json = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              let signed = (json["signedURL"] ?? json["signedUrl"]) as? String,
              !signed.isEmpty else { return nil }
        if signed.hasPrefix("http://") || signed.hasPrefix("https://") { return URL(string: signed) }
        let relative = signed.hasPrefix("/") ? signed : "/" + signed
        return URL(string: "\(apiBase)/storage/v1\(relative)")
    }

    enum Outcome: Equatable {
        case signed(URL)
        /// The server will not sign for this session (no access, or the session itself was refused).
        case refused(status: Int)
        /// Worth asking again later: offline, a timeout, a server error, rate limiting.
        case unavailable
    }

    static func outcome(status: Int, apiBase: String, responseData: Data) -> Outcome {
        switch status {
        case 200..<300:
            return signedImageURL(apiBase: apiBase, responseData: responseData).map(Outcome.signed) ?? .unavailable
        case 400, 401, 403, 404:
            return .refused(status: status)
        default:
            return .unavailable
        }
    }

    /// Which background ids still need a signed address, and the addresses already signed.
    struct State: Equatable {
        struct Address: Equatable {
            let url: URL
            let expiresAt: Date
        }

        private(set) var addresses: [String: Address] = [:]
        private(set) var inFlight: Set<String> = []
        /// Set by the first refusal: nothing more is asked for in this session.
        private(set) var refusedStatus: Int?

        func url(for id: String, now: Date) -> URL? {
            guard let address = addresses[id], now < address.expiresAt.addingTimeInterval(-ProfileBackgroundSigning.expiryMargin) else {
                return nil
            }
            return address.url
        }

        func shouldRequest(_ id: String, now: Date) -> Bool {
            refusedStatus == nil && !inFlight.contains(id) && url(for: id, now: now) == nil
        }

        mutating func begin(_ id: String) { inFlight.insert(id) }

        /// `requestedAt` is when the request was sent, so the kept lifetime never outlasts the server's.
        mutating func finish(_ id: String, outcome: Outcome, requestedAt: Date) {
            inFlight.remove(id)
            switch outcome {
            case .signed(let url):
                addresses[id] = Address(url: url, expiresAt: requestedAt.addingTimeInterval(ProfileBackgroundSigning.lifetime))
            case .refused(let status):
                refusedStatus = status
                addresses.removeAll()
            case .unavailable:
                break
            }
        }
    }
}

/// Downloaded catalog background images, kept in `Library/Caches` so Who's Watching can show them
/// at startup before any request. Only image bytes are stored, never a signed address; each file is
/// named by the background's id and `asset_version`, so a new version replaces the old file.
struct ProfileBackgroundImageFiles: Sendable {
    let directory: URL
    private var fileManager: FileManager { .default }

    init(directory: URL) {
        self.directory = directory
    }

    static var standard: ProfileBackgroundImageFiles {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return ProfileBackgroundImageFiles(directory: caches.appendingPathComponent("ProfileBackgrounds", isDirectory: true))
    }

    /// "<id>@v<asset_version>.<ext>": the id keeps only letters, digits, "-" and "_", so "@" can
    /// only be the separator. Nil when the item has no path or no usable id.
    static func fileName(for item: ProfileBackgroundCatalogItem) -> String? {
        guard let path = item.objectPath else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let id = String(item.id.unicodeScalars.filter { $0.isASCII && allowed.contains($0) })
        guard !id.isEmpty else { return nil }
        let ext = (path as NSString).pathExtension.lowercased()
        return "\(id)@v\(item.assetVersion).\(ext.isEmpty ? "img" : ext)"
    }

    /// Of the files present, those that are not one of the names to keep.
    static func namesToRemove(present: [String], keeping keep: Set<String>) -> [String] {
        present.filter { !keep.contains($0) }.sorted()
    }

    func read(_ item: ProfileBackgroundCatalogItem) -> Data? {
        guard let name = Self.fileName(for: item) else { return nil }
        return try? Data(contentsOf: directory.appendingPathComponent(name))
    }

    /// Stores the image and removes any other version of the same background.
    @discardableResult
    func write(_ data: Data, for item: ProfileBackgroundCatalogItem) -> Bool {
        guard let name = Self.fileName(for: item) else { return false }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            return false
        }
        let prefix = String(name[..<name.firstIndex(of: "@")!]) + "@"
        for other in presentNames() where other != name && other.hasPrefix(prefix) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(other))
        }
        return true
    }

    /// Keeps only the files for these items (the backgrounds the profiles use).
    func retainOnly(_ items: [ProfileBackgroundCatalogItem]) {
        let keep = Set(items.compactMap(Self.fileName(for:)))
        for name in Self.namesToRemove(present: presentNames(), keeping: keep) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    func removeAll() {
        try? fileManager.removeItem(at: directory)
    }

    func presentNames() -> [String] {
        (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
    }
}

@MainActor
final class ProfileBackgroundCatalogStore: ObservableObject {
    static let shared = ProfileBackgroundCatalogStore()

    @Published private(set) var items: [ProfileBackgroundCatalogItem] = []
    private var byId: [String: ProfileBackgroundCatalogItem] = [:]
    private var isLoading = false
    private var hasLoaded = false
    private var attempts = 0

    private static let cacheKey = "nuvio.tv.profileBackgroundCatalog.v2"
    private static let legacyCacheKey = "nuvio.tv.profileBackgroundCatalog.v1"
    private static let storageDirectoryName = "profileBackgroundCatalog"
    private static let maxAttempts = 3

    private init() {
        // v1 also held five built-in presets the server does not have, so it is dropped unread.
        LargePayloadStore.remove(key: Self.legacyCacheKey, directory: Self.storageDirectoryName)
        UserDefaults.standard.removeObject(forKey: Self.legacyCacheKey)
        hydrateFromCache()
    }

    private func hydrateFromCache() {
        let data: Data? = {
            if let fileData = LargePayloadStore.read(key: Self.cacheKey, directory: Self.storageDirectoryName) {
                return fileData
            }
            guard let legacy = UserDefaults.standard.data(forKey: Self.cacheKey) else { return nil }
            if LargePayloadStore.write(legacy, key: Self.cacheKey, directory: Self.storageDirectoryName) {
                UserDefaults.standard.removeObject(forKey: Self.cacheKey)
            }
            return legacy
        }()
        guard let data,
              let cached = try? JSONDecoder().decode([ProfileBackgroundCatalogItem].self, from: data),
              !cached.isEmpty else { return }
        apply(cached)
    }

    func loadIfNeeded() {
        guard !hasLoaded, !isLoading, AuthConfig.isConfigured else { return }
        isLoading = true
        Task { await load() }
    }

    /// The picker lists exactly what the server's catalog has.
    private func apply(_ catalog: [ProfileBackgroundCatalogItem]) {
        items = catalog
        byId = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func load() async {
        defer { isLoading = false }
        attempts += 1
        guard let url = URL(string: "\(AuthConfig.normalizedAPIBaseURL)/rest/v1/rpc/get_member_profile_background_catalog") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(AuthConfig.apiKey, forHTTPHeaderField: "apikey")
        let sessionToken = SessionStore().load()?.accessToken
        let token = (sessionToken?.isEmpty == false) ? sessionToken! : AuthConfig.apiKey
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data("{}".utf8)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                scheduleRetry()
                return
            }
            let decoded = try JSONDecoder().decode([ProfileBackgroundCatalogItem].self, from: data)
            apply(decoded)
            hasLoaded = true
            if let encoded = try? JSONEncoder().encode(items) {
                if LargePayloadStore.write(encoded, key: Self.cacheKey, directory: Self.storageDirectoryName) {
                    UserDefaults.standard.removeObject(forKey: Self.cacheKey)
                }
            }
        } catch {
            scheduleRetry()
        }
    }

    private func scheduleRetry() {
        guard attempts < Self.maxAttempts else { return }
        let delay = Double(attempts) * 2
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !self.hasLoaded else { return }
            self.isLoading = true
            await self.load()
        }
    }

    /// Signed addresses for the catalog's images, in memory only.
    @Published private(set) var signing = ProfileBackgroundSigning.State()
    private var didLogMissingSession = false

    /// Ids a stored background may be found under: its own, then the server's spelling of the
    /// retired built-in presets ("open_road" is "open-road" in the catalog).
    nonisolated static func catalogIDCandidates(for id: String) -> [String] {
        let dashed = id.replacingOccurrences(of: "_", with: "-")
        return dashed == id ? [id] : [id, dashed]
    }

    func item(for id: String?) -> ProfileBackgroundCatalogItem? {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        for candidate in Self.catalogIDCandidates(for: id) {
            if let item = byId[candidate] { return item }
        }
        return nil
    }

    /// A catalog background's image is its signed address while one is valid (nil until it is
    /// signed); any other id that is itself a web address is returned as it is.
    func imageURL(for id: String?) -> URL? {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        if let item = item(for: id) {
            return signing.url(for: item.id, now: Date())
        }
        guard let url = URL(string: id),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        return url
    }

    func effectiveBackgroundURL(backgroundUrl: String?, backgroundId: String?) -> URL? {
        if let urlStr = backgroundUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !urlStr.isEmpty,
           let url = URL(string: urlStr),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           url.host != nil {
            return url
        }
        if let bgId = backgroundId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bgId.isEmpty {
            return imageURL(for: bgId)
        }
        return nil
    }

    /// Asks the server to sign a catalog background's image when it has no valid signed address.
    /// Only the signed-in session may ask: without one (or with one past its expiry, until the
    /// account sync renews it) nothing is requested, and no other key is ever used. The first
    /// refusal stops signing for the rest of the session.
    func ensureSignedURL(for id: String?) async {
        guard let item = item(for: id), let path = item.objectPath else { return }
        let requestedAt = Date()
        guard signing.shouldRequest(item.id, now: requestedAt) else { return }
        guard let session = SessionStore().load(), !session.accessToken.isEmpty, !session.isExpired else {
            if !didLogMissingSession {
                didLogMissingSession = true
                print("[ProfileBackground] No valid signed-in session: background images are not requested.")
            }
            return
        }
        let apiBase = AuthConfig.normalizedAPIBaseURL
        guard let url = ProfileBackgroundSigning.signRequestURL(apiBase: apiBase, path: path) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(AuthConfig.apiKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = ProfileBackgroundSigning.requestBody

        signing.begin(item.id)
        let outcome: ProfileBackgroundSigning.Outcome
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            outcome = ProfileBackgroundSigning.outcome(status: status, apiBase: apiBase, responseData: data)
        } catch {
            outcome = .unavailable
        }
        signing.finish(item.id, outcome: outcome, requestedAt: requestedAt)
        if case .refused(let status) = outcome {
            // Nothing this session may not fetch stays on screen or on disk.
            imageFiles.removeAll()
            decodedImages.removeAllObjects()
            print("[ProfileBackground] The server refused to sign background images for this session (HTTP \(status)); they stay hidden until the next launch.")
        }
    }

    // MARK: Images

    private let imageFiles = ProfileBackgroundImageFiles.standard
    /// Decoded images; tvOS may empty this under memory pressure, and they are read from disk again.
    private let decodedImages: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
    private var imageLoads: [String: Task<UIImage?, Never>] = [:]

    /// The catalog background shown from the image store: nil when a custom web address takes
    /// precedence, the id is not in the catalog, or the image is animated (shown by address).
    func storedImageItem(backgroundUrl: String?, backgroundId: String?) -> ProfileBackgroundCatalogItem? {
        if let custom = backgroundUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty,
           let url = URL(string: custom), let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https", url.host != nil {
            return nil
        }
        guard let item = item(for: backgroundId), let path = item.objectPath,
              (path as NSString).pathExtension.lowercased() != "gif" else { return nil }
        return item
    }

    /// The decoded image if it is already in memory.
    func cachedImage(for item: ProfileBackgroundCatalogItem) -> UIImage? {
        guard let name = ProfileBackgroundImageFiles.fileName(for: item) else { return nil }
        return decodedImages.object(forKey: name as NSString)
    }

    /// The background's image: from memory, else from disk, else signed and downloaded once with
    /// the signed-in session and stored. Nil while that is impossible (no session, refused, offline).
    func image(for item: ProfileBackgroundCatalogItem) async -> UIImage? {
        guard let name = ProfileBackgroundImageFiles.fileName(for: item) else { return nil }
        if let image = decodedImages.object(forKey: name as NSString) { return image }
        guard signing.refusedStatus == nil else { return nil }
        if let load = imageLoads[name] { return await load.value }
        let load = Task { await self.loadImage(item, name: name) }
        imageLoads[name] = load
        let image = await load.value
        imageLoads[name] = nil
        return image
    }

    /// Loads every profile's background ahead of the first switch, and drops stored images no
    /// profile uses any more.
    func prepareImages(forBackgroundIds ids: [String]) async {
        let unique = Array(Set(ids))
        let items = unique.compactMap { item(for: $0) }
        // Prune only when every id is known, so a catalog that has not loaded yet deletes nothing.
        if items.count == unique.count {
            let files = imageFiles
            let retained = items.filter { storedImageItem(backgroundUrl: nil, backgroundId: $0.id) != nil }
            await Task.detached(priority: .utility) { files.retainOnly(retained) }.value
        }
        await withTaskGroup(of: Void.self) { group in
            for item in items where storedImageItem(backgroundUrl: nil, backgroundId: item.id) != nil {
                group.addTask { _ = await self.image(for: item) }
            }
        }
    }

    private func loadImage(_ item: ProfileBackgroundCatalogItem, name: String) async -> UIImage? {
        let files = imageFiles
        if let image = await Task.detached(priority: .userInitiated, operation: {
            files.read(item).flatMap(Self.decode)
        }).value {
            remember(image, name: name)
            return image
        }

        await ensureSignedURL(for: item.id)
        guard let url = signing.url(for: item.id, now: Date()) else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              signing.refusedStatus == nil else { return nil }
        guard let image = await Task.detached(priority: .userInitiated, operation: { Self.decode(data) }).value else {
            return nil
        }
        _ = await Task.detached(priority: .utility) { files.write(data, for: item) }.value
        remember(image, name: name)
        return image
    }

    private func remember(_ image: UIImage, name: String) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        decodedImages.setObject(image, forKey: name as NSString, cost: Int(pixels * 4))
    }

    /// Decoded off the main thread, so showing the image does not stall the focus animation.
    nonisolated static func decode(_ data: Data) -> UIImage? {
        UIImage(data: data)?.preparingForDisplay()
    }
}

// MARK: - Profile Background Picker Sheet

struct ProfileBackgroundPickerSheet: View {
    @Binding var isPresented: Bool
    let title: String
    let standardColor: Color
    @State private var selectedBackgroundId: String?
    @State private var selectedBackgroundUrl: String?
    @State private var customURL: String
    @State private var isEditingCustomURL = false
    @FocusState private var isCustomURLFieldFocused: Bool
    @ObservedObject private var catalog = ProfileBackgroundCatalogStore.shared
    let onSave: (String?, String?) -> Void

    init(
        isPresented: Binding<Bool>,
        title: String,
        standardColor: Color,
        initialBackgroundId: String?,
        initialBackgroundUrl: String?,
        onSave: @escaping (String?, String?) -> Void
    ) {
        _isPresented = isPresented
        self.title = title
        self.standardColor = standardColor
        _selectedBackgroundId = State(initialValue: initialBackgroundId)
        _selectedBackgroundUrl = State(initialValue: initialBackgroundUrl)
        _customURL = State(initialValue: initialBackgroundUrl ?? "")
        self.onSave = onSave
    }

    private var previewURL: String? {
        let trimmed = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return selectedBackgroundUrl
    }

    private var previewID: String? {
        let trimmed = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty || selectedBackgroundUrl != nil { return nil }
        return selectedBackgroundId
    }

    private var isStandardSelected: Bool {
        selectedBackgroundId == nil && selectedBackgroundUrl == nil && customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            ProfileBackground(
                targetColor: standardColor,
                backgroundUrl: previewURL,
                backgroundId: previewID
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 24) {
                // Header with live preview
                HStack(alignment: .center, spacing: 28) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.string("profile_background_title", fallback: "Profile Background"))
                            .font(.system(size: 42, weight: .bold))
                            .foregroundColor(.white)

                        Text(title)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundColor(.white.opacity(0.62))
                    }

                    Spacer()

                    // Live preview box
                    ZStack {
                        ProfileBackground(
                            targetColor: standardColor,
                            backgroundUrl: previewURL,
                            backgroundId: previewID
                        )
                        .frame(width: 256, height: 144)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.white.opacity(0.35), lineWidth: 2)
                        )
                    }
                    .frame(width: 256, height: 144)
                }

                // Custom URL input
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.string("profile_custom_background_url_title", fallback: "Custom Image or Animated GIF URL"))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white.opacity(0.72))

                    Button {
                        isEditingCustomURL = true
                    } label: {
                        SettingsGlassTextField(
                            text: $customURL,
                            placeholder: "https://example.com/background.gif",
                            focused: isCustomURLFieldFocused,
                            isEditing: $isEditingCustomURL,
                            fieldWidth: 760,
                            onCommit: applyCustomURL
                        )
                    }
                    .buttonStyle(ProfilePlainButtonStyle())
                    .focused($isCustomURLFieldFocused)
                    .focusEffectDisabledIfAvailable()

                    Text(L10n.string(
                        "profile_custom_background_url_hint",
                        fallback: "Paste a direct link to an animated GIF or image, or choose a contributor preset below."
                    ))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white.opacity(0.48))
                }

                // Presets
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.string("profile_background_presets_title", fallback: "Curated Presets"))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white.opacity(0.72))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 20) {
                            // Standard mesh gradient
                            ProfileBackgroundGridCell(
                                title: L10n.string("profile_background_normal", fallback: "Standard"),
                                isSelected: isStandardSelected
                            ) {
                                selectStandard()
                            } preview: {
                                ProfileBackground(
                                    targetColor: standardColor,
                                    backgroundUrl: nil,
                                    backgroundId: nil
                                )
                            }

                            // Curated contributor presets
                            ForEach(catalog.items) { item in
                                ProfileBackgroundGridCell(
                                    title: item.displayName,
                                    isSelected: selectedBackgroundId == item.id && customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ) {
                                    selectPreset(item)
                                } preview: {
                                    ProfileBackground(
                                        targetColor: standardColor,
                                        backgroundUrl: nil,
                                        backgroundId: item.id
                                    )
                                }
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                    }
                }

                HStack(spacing: 16) {
                    ProfileAvatarPickerButton(
                        title: L10n.string("profile_cancel", fallback: "Cancel"),
                        systemImage: "xmark"
                    ) {
                        isPresented = false
                    }

                    ProfileAvatarPickerButton(
                        title: L10n.string("profile_save", fallback: "Save"),
                        systemImage: "checkmark",
                        prominent: true
                    ) {
                        saveSelection()
                    }
                }
            }
            .padding(.horizontal, 84)
            .padding(.vertical, 54)
            .frame(maxWidth: 1180, maxHeight: .infinity)
        }
        .onAppear {
            catalog.loadIfNeeded()
        }
    }

    private func selectStandard() {
        selectedBackgroundId = nil
        selectedBackgroundUrl = nil
        customURL = ""
    }

    private func selectPreset(_ item: ProfileBackgroundCatalogItem) {
        selectedBackgroundId = item.id
        selectedBackgroundUrl = nil
        customURL = ""
    }

    private func applyCustomURL() {
        let trimmed = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            selectedBackgroundId = nil
            selectedBackgroundUrl = trimmed
        }
        isEditingCustomURL = false
    }

    private func saveSelection() {
        let trimmedCustom = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty {
            onSave(nil, trimmedCustom)
        } else if let bgId = selectedBackgroundId {
            onSave(bgId, nil)
        } else {
            onSave(nil, nil)
        }
        isPresented = false
    }
}

private struct ProfileBackgroundGridCell<Content: View>: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let preview: () -> Content
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                preview()
                    .frame(width: 176, height: 99)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(
                                isSelected || isFocused ? Color.white : Color.white.opacity(0.18),
                                lineWidth: isFocused ? AppFocusOutline.width : (isSelected ? 3 : 1)
                            )
                    )
                    .scaleEffect(isFocused ? 1.08 : 1)
                    .animation(.easeInOut(duration: 0.15), value: isFocused)

                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white.opacity(isFocused ? 1 : (isSelected ? 0.95 : 0.68)))
                    .lineLimit(1)
            }
        }
        .buttonStyle(PosterCardButtonStyle())
        .focused($isFocused)
        .focusEffectDisabledIfAvailable()
    }
}

import SwiftUI

/// 목적지 검색 시트.
/// - 실제 모드: KNSDK 장소 검색(reqPoiText) → 결과 선택 → 현재 위치에서 경로 안내 시작
/// - 데모 모드: 앱 키 없이 미리 볼 가상 목적지 목록
struct DestinationSearchView: View {
    @EnvironmentObject private var navi: KakaoNaviManager
    @EnvironmentObject private var controller: VehicleController
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @FocusState private var searchFieldFocused: Bool

    private struct DemoDestination: Identifiable {
        let name: String
        let address: String
        var id: String { name }
    }

    private let demoDestinations: [DemoDestination] = [
        DemoDestination(name: "강남역 2호선 입구", address: "서울 강남구 강남대로 396"),
        DemoDestination(name: "서울아산병원", address: "서울 송파구 올림픽로43길 88"),
        DemoDestination(name: "구로디지털단지역", address: "서울 구로구 도림천로 477"),
        DemoDestination(name: "인천국제공항 제1터미널", address: "인천 중구 공항로 272"),
    ]

    var body: some View {
        NavigationStack {
            Group {
                if controller.isDemoMode {
                    demoList
                } else if !navi.hasStoredKey {
                    keyMissingView
                } else {
                    realSearchView
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("목적지 검색")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("닫기") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
    }

    // MARK: - Demo destination picker

    private var demoList: some View {
        List {
            Section {
                ForEach(demoDestinations) { destination in
                    Button {
                        navi.demoDestinationName = destination.name
                        navi.demoGuidanceActive = true
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "mappin.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(destination.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(destination.address)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            if navi.demoDestinationName == destination.name {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("데모 목적지")
            } footer: {
                Text("데모 모드에서는 앱 키 없이 가상 지도 위에서 길안내 HUD(속도·단속카메라·기어·배터리)를 미리 볼 수 있습니다. 실제 길안내는 설정에서 카카오 네이티브 앱 키를 입력한 뒤 데모 모드를 끄고 사용하세요.")
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - Key missing

    private var keyMissingView: some View {
        VStack(spacing: 14) {
            Image(systemName: "key.horizontal")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Text("카카오 네이티브 앱 키가 필요합니다")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            Text("설정(⚙️) → 카카오내비 섹션에서 카카오디벨로퍼스의 네이티브 앱 키를 입력하면\n장소 검색과 전체 화면 길안내를 사용할 수 있습니다.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 28)
            Button {
                dismiss()
            } label: {
                Label("닫고 설정으로 이동", systemImage: "gearshape.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Color.black)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Real search

    private var realSearchView: some View {
        VStack(spacing: 0) {
            searchBar
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)

            if !navi.sdkState.isReady && navi.sdkState != .initializing {
                statusMessage("카카오내비 SDK가 준비되지 않았습니다. 설정에서 앱 키를 확인해 주세요.", color: Theme.amber)
            }

            if navi.isSearching {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("장소를 검색하는 중…")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.top, 28)
                Spacer()
            } else if let error = navi.searchError {
                statusMessage(error, color: Theme.amber)
                Spacer()
            } else if navi.searchResults.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                    Text("목적지 이름(예: 강남역, 서울아산병원)을 입력하고 검색하세요.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 28)
                    Text("출발지는 현재 위치(GPS) 기준입니다.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.top, 34)
                Spacer()
            } else {
                List {
                    Section {
                        ForEach(Array(navi.searchResults.enumerated()), id: \.offset) { _, place in
                            Button {
                                navi.startGuidance(to: place)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 20))
                                        .foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(place.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Theme.textPrimary)
                                        if !place.address.isEmpty {
                                            Text(place.address)
                                                .font(.caption)
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(Theme.accent)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("검색 결과 \(navi.searchResults.count)곳 · 누르면 바로 길안내를 시작합니다")
                    }
                    .listRowBackground(Theme.card)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            TextField("목적지 검색", text: $query)
                .focused($searchFieldFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    navi.search(query)
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    navi.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("검색어 지우기")
            }
            Button("검색") {
                navi.search(query)
            }
            .font(.subheadline.weight(.semibold))
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.stroke, lineWidth: 1)
        )
    }

    private func statusMessage(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, 24)
    }
}

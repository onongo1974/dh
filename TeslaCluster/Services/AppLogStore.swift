import Combine
import Foundation

/// 로그 출처. 한 배열에서 시간순으로 합쳐 보여 주기 위해 구분만 남깁니다.
enum AppLogSource {
    case vehicle
    case kakao
}

/// 타임스탬프를 가진 로그 한 줄.
struct AppLogEntry: Identifiable, Equatable {
    let id: UUID
    let date: Date
    let source: AppLogSource
    let message: String
}

/// 차량(BLE)·카카오내비 로그를 하나의 배열에 시간순으로 모으는 앱 공용 로그 저장소.
///
/// build-13 까지는 `VehicleController.logLines` 와 `KakaoNaviManager.logLines` 가
/// 각자 문자열 배열을 들고 있어서, 설정 화면에서 두 배열을 단순히 이어 붙였습니다.
/// 그 결과 `[14:14:19] BLE 로그` 뒤에 `[13:44:00] 카카오 로그` 가 붙어 시간 순서가
/// 뒤섞여 보였습니다. 이제 모든 로그에 `Date` 를 붙여 단일 배열에 시간순으로 넣고,
/// 화면 표시와 `로그 복사` 모두 이 배열 하나만 사용합니다.
@MainActor
final class AppLogStore: ObservableObject {

    static let shared = AppLogStore()

    /// 두 출처를 합친 전체 보관 한도(오래된 것부터 버림).
    static let maxEntries = 360

    /// 시간순(오래된 → 최신)으로 정렬된 전체 로그.
    @Published private(set) var entries: [AppLogEntry] = []

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private init() {}

    func add(_ message: String, source: AppLogSource, date: Date = Date()) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let entry = AppLogEntry(id: UUID(), date: date, source: source, message: trimmed)

        // 대부분은 최신이라 끝에 붙지만, 늦게 도착한 과거 시각의 로그도 제자리에 넣습니다.
        if let last = entries.last, date < last.date {
            var low = 0
            var high = entries.count
            while low < high {
                let mid = (low + high) / 2
                if entries[mid].date <= date {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            entries.insert(entry, at: low)
        } else {
            entries.append(entry)
        }

        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    /// `[HH:mm:ss] 메시지` / 카카오 로그는 `[HH:mm:ss] 카카오: 메시지` 형식.
    static func formattedLine(for entry: AppLogEntry) -> String {
        let stamp = timeFormatter.string(from: entry.date)
        switch entry.source {
        case .vehicle:
            return "[\(stamp)] \(entry.message)"
        case .kakao:
            return "[\(stamp)] 카카오: \(entry.message)"
        }
    }

    /// 시간순(오래된 → 최신) 전체 로그 줄. `로그 복사` 에 사용합니다.
    var lines: [String] {
        entries.map { Self.formattedLine(for: $0) }
    }

    /// 화면에 보여 줄 최신 20줄(시간순).
    var recentLines: [String] {
        entries.suffix(20).map { Self.formattedLine(for: $0) }
    }

    func clear() {
        entries.removeAll()
    }
}

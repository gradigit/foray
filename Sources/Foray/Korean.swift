import Catalog
import Foundation

/// The Korean words for everything Foray brings itself. They work as aliases, so either keyboard layout finds them, and
/// so do their first consonants (ㅅㅈ for 설정). A test fails when a command, page or setting has none.
enum Korean {
  /// Whether `typed` is one of `words`, also with the other keyboard layout on: 샤ㅡㄷㄱ is timer, xkdlaj is 타이머.
  static func typed(_ typed: some StringProtocol, _ words: [String]) -> Bool {
    let word = typed.lowercased().precomposedStringWithCanonicalMapping
    if words.contains(word) { return true }
    if let keys = Dubeolsik.keys(word) { return words.contains { $0.utf8.first! < 128 && $0 == keys } }
    return words.contains { $0.utf8.first! >= 128 && Dubeolsik.keys($0) == word }
  }
  /// What follows one of `words` and a space: "테마 유리" → "유리".
  static func after(_ words: [String], in text: String) -> String? {
    guard let space = text.firstIndex(of: " "), typed(text[..<space], words) else { return nil }
    return text[text.index(after: space)...].trimmingCharacters(in: .whitespaces)
  }
  static func add(_ words: [String]?, to aliases: [String]?) -> [String]? {
    guard let words else { return aliases }
    let old = aliases ?? []
    return old + words.filter { !old.contains($0) }
  }

  static let actions: [String: [String]] = [
    "lock": ["잠금", "화면 잠금", "잠그기"], "sleep": ["잠자기", "재우기", "절전"], "displayoff": ["화면 끄기", "디스플레이 끄기"],
    "screensaver": ["화면 보호기"],
    "meeting": ["회의 참가", "다음 회의", "미팅 참가"],
    "restart": ["재시동", "재시작", "다시 시작"], "shutdown": ["시스템 종료", "종료", "전원 끄기", "컴퓨터 끄기"], "logout": ["로그아웃"],
    "emptytrash": ["휴지통 비우기"], "darkmode": ["다크 모드", "어두운 모드", "라이트 모드", "화면 모드"],
    "eject": ["디스크 꺼내기", "추출"], "hiddenfiles": ["숨김 파일", "가려진 파일"], "hideothers": ["다른 앱 가리기", "모두 가리기"],
    "quitall": ["모든 앱 종료", "앱 종료", "전체 종료"], "nightshift": ["나이트 시프트", "야간 모드", "블루라이트"],
    "lidawake": ["덮개 닫고 켜두기", "뚜껑", "덮개"], "caffeinate": ["잠자기 방지", "카페인", "깨어 있기"],
    "keepdisplay": ["화면 켜두기", "화면 켜놓기", "화면 보호기 끄기"],
    "spotify:playpause": ["스포티파이 재생", "스포티파이 일시정지"], "spotify:next": ["스포티파이 다음 곡"], "spotify:previous": ["스포티파이 이전 곡"],
    "media:play": ["재생", "일시정지", "멈춤"], "media:next": ["다음 곡", "다음 노래"], "media:previous": ["이전 곡", "이전 노래"],
    "volumeup": ["볼륨 올리기", "볼륨 높이기", "볼륨 크게", "소리 크게", "소리 키우기", "음량 올리기"],
    "volumedown": ["볼륨 내리기", "볼륨 낮추기", "볼륨 작게", "소리 작게", "소리 줄이기", "음량 내리기"],
    "mute": ["음소거", "소리 끄기", "소리 켜기", "무음"], "micmute": ["마이크 끄기", "마이크 켜기", "마이크 음소거"],
    "brightnessup": ["밝기 올리기", "밝기 높이기", "화면 밝게", "밝게"], "brightnessdown": ["밝기 내리기", "밝기 낮추기", "화면 어둡게", "어둡게"],
    "autobrightness": ["자동 밝기", "밝기 자동 조절"],
    "keyslightup": ["키보드 밝게", "키보드 밝기 올리기", "키보드 조명"], "keyslightdown": ["키보드 어둡게", "키보드 밝기 내리기"],
    "truetone": ["트루톤", "트루 톤"], "wifi": ["와이파이 켜기", "와이파이 끄기", "무선 인터넷"], "bluetooth": ["블루투스 켜기", "블루투스 끄기"],
    "output": ["소리 출력", "출력 장치", "스피커", "스피커 바꾸기"], "input": ["소리 입력", "입력 장치", "마이크"],
  ]
  /// "volume:40" is a volume, "output:…" an output.
  static func action(_ id: String) -> [String]? { actions[id] ?? actions[String(id.prefix { $0 != ":" })] }

  static let layouts: [String: [String]] = [
    "left_half": ["왼쪽 절반"], "right_half": ["오른쪽 절반"], "top_half": ["위쪽 절반"], "bottom_half": ["아래쪽 절반"],
    "left_third": ["왼쪽 3분의 1"], "center_third": ["가운데 3분의 1"], "right_third": ["오른쪽 3분의 1"],
    "left_two_thirds": ["왼쪽 3분의 2"], "right_two_thirds": ["오른쪽 3분의 2"],
    "top_left_quarter": ["왼쪽 위"], "top_right_quarter": ["오른쪽 위"], "bottom_left_quarter": ["왼쪽 아래"], "bottom_right_quarter": ["오른쪽 아래"],
    "first_fourth": ["첫 번째 4분의 1"], "second_fourth": ["두 번째 4분의 1"], "third_fourth": ["세 번째 4분의 1"], "last_fourth": ["마지막 4분의 1"],
    "maximize": ["최대화", "창 최대화", "창 채우기"], "center": ["창 가운데"], "reasonable_size": ["적당한 크기"], "undo": ["창 되돌리기", "창 복원"],
    "send_left": ["왼쪽 화면으로"], "send_right": ["오른쪽 화면으로"],
  ]
  static let folders: [String: [String]] = [
    "Home": ["홈 폴더"], "Desktop": ["데스크탑", "바탕화면"], "Documents": ["문서"], "Applications": ["응용 프로그램"],
    "iCloud Drive": ["아이클라우드"], "Screenshots": ["스크린샷", "화면 캡처"], "Trash": ["휴지통"], "Library": ["라이브러리"],
    "Downloads": ["다운로드"],
  ]
  /// The pages of System Settings, as macOS calls them in Korean, and everyday words for them.
  static let panes: [String: [String]] = [
    "Sound": ["사운드", "소리", "볼륨", "음량"], "Displays": ["디스플레이", "모니터", "해상도", "화면 밝기"], "Wi-Fi": ["와이파이", "무선"],
    "Bluetooth": ["블루투스"], "Network": ["네트워크", "인터넷"], "VPN": ["브이피엔"], "Battery": ["배터리", "저전력 모드"], "General": ["일반"],
    "About This Mac": ["이 맥에 관하여", "맥 정보"], "Software Update": ["소프트웨어 업데이트"], "Storage": ["저장 공간"],
    "AirDrop & Handoff": ["에어드롭", "핸드오프"], "Login Items & Extensions": ["로그인 항목", "시작 프로그램", "확장 프로그램"],
    "Language & Region": ["언어 및 지역", "언어"], "Date & Time": ["날짜 및 시간", "시간대"], "Sharing": ["공유", "컴퓨터 이름"],
    "Time Machine": ["타임머신", "백업"], "Transfer or Reset": ["전송 또는 재설정", "초기화"], "Startup Disk": ["시동 디스크"],
    "Device Management": ["기기 관리", "프로파일"], "Accessibility": ["손쉬운 사용", "접근성"], "Appearance": ["화면 모드", "외관"],
    "Control Center": ["제어 센터", "메뉴 막대"], "Siri": ["시리", "애플 인텔리전스"], "Spotlight": ["스포트라이트"],
    "Privacy & Security": ["개인정보 보호 및 보안", "보안", "권한"], "Desktop & Dock": ["데스크탑 및 독", "독", "핫 코너"],
    "Wallpaper": ["배경화면"], "Lock Screen": ["잠금 화면"], "Notifications": ["알림"], "Focus": ["집중 모드", "방해금지"],
    "Screen Time": ["스크린 타임"], "Touch ID & Password": ["터치 아이디", "지문", "암호"], "Users & Groups": ["사용자 및 그룹", "계정"],
    "Internet Accounts": ["인터넷 계정"], "Apple Account": ["애플 계정", "애플 아이디"], "Family": ["가족"],
    "Wallet & Apple Pay": ["지갑 및 애플페이", "애플페이"], "Keyboard": ["키보드", "단축키", "입력 소스", "한영 전환"], "Mouse": ["마우스"],
    "Trackpad": ["트랙패드", "제스처"], "Printers & Scanners": ["프린터 및 스캐너", "프린터", "스캐너"], "Game Controllers": ["게임 컨트롤러"],
    "Game Center": ["게임 센터"], "Headphones": ["헤드폰", "에어팟"],
  ]
  /// Apps people know by a Korean name that the app itself doesn't give. The rest is read from the apps.
  static let apps: [String: [String]] = [
    "Finder": ["파인더"], "Mail": ["메일"], "App Store": ["앱스토어"], "FaceTime": ["페이스타임"], "Freeform": ["프리폼"],
    "Mission Control": ["미션 컨트롤"], "Siri": ["시리"], "QuickTime Player": ["퀵타임"], "Time Machine": ["타임머신"], "Automator": ["오토메이터"],
    "Photo Booth": ["포토부스"], "TV": ["티비"], "News": ["뉴스"], "Games": ["게임"], "Grapher": ["그래퍼"], "Image Playground": ["이미지 플레이그라운드"],
    "Safari": ["사파리"], "Google Chrome": ["크롬", "구글 크롬"], "Firefox": ["파이어폭스"], "Arc": ["아크"], "Microsoft Edge": ["엣지"], "Whale": ["웨일"],
    "Slack": ["슬랙"], "Discord": ["디스코드"], "Telegram": ["텔레그램"], "WhatsApp": ["왓츠앱"], "KakaoTalk": ["카카오톡", "카톡"], "LINE": ["라인"],
    "zoom.us": ["줌"], "Notion": ["노션"], "Figma": ["피그마"], "Spotify": ["스포티파이"], "Claude": ["클로드"], "ChatGPT": ["챗지피티"],
    "Ghostty": ["고스티"], "Cursor": ["커서"], "Visual Studio Code": ["비주얼 스튜디오 코드"], "Xcode": ["엑스코드"], "Obsidian": ["옵시디언"],
    "1Password": ["원패스워드"], "Microsoft Word": ["워드"], "Microsoft Excel": ["엑셀"], "Microsoft PowerPoint": ["파워포인트"],
    "Keynote": ["키노트"], "Numbers": ["넘버스"], "Pages": ["페이지스"], "System Settings": ["환경설정"], "Calendar": ["달력"],
  ]
  static let foray = ["포레이 설정", "설정"], updates = ["포레이 업데이트", "업데이트"], welcome = ["포레이 환영", "환영", "둘러보기"]

  /// For the search in Foray's settings, by Setting.id.
  static let settings: [String: String] = [
    "toggle": "단축키 열기 보이기 가리기", "login": "로그인 시작 자동 실행", "updates": "업데이트 버전", "around": "사용법 도움말 키", "welcome": "환영 처음 둘러보기",
    "theme": "테마 색 모양 디자인", "ownTheme": "테마 만들기 디자인", "rows": "결과 개수 줄 높이", "animations": "애니메이션 움직임", "glossy": "유리 광택", "scrim": "어둡기 투명도",
    "adaptive": "학습 순위 기록", "korean": "한글 한국어 자판", "features": "기능 끄기 켜기", "excluded": "앱 제외 숨기기", "measure": "속도 성능 측정", "reset": "초기화 학습 지우기",
    "links": "바로가기 링크 단축키", "hotkeys": "단축키 키보드 핫키", "snippets": "문구 상용구 스니펫", "screenshotsFolder": "스크린샷 화면 캡처 폴더", "searchPrefix": "검색 접두어", "searchURL": "검색 엔진 구글", "altSearchURL": "두번째 검색 엔진", "webFallback": "웹 검색",
    "commandBrowser": "브라우저 크롬", "optionBrowser": "브라우저 사파리", "projectFolders": "프로젝트 폴더", "tempSuffix": "임시 폴더", "agents": "에이전트 클로드 코덱스",
    "findFiles": "파일 찾기 이름 검색 전체", "folders": "검색 폴더", "documentExtensions": "문서 확장자", "ignoredFiles": "파일 제외 무시",
    "spotify": "스포티파이 연결 로그인 음악", "spotifyGuide": "스포티파이 앱 만들기 안내", "spotifyRedirect": "스포티파이 주소", "spotifyClientID": "스포티파이 클라이언트 아이디", "permissions": "권한 손쉬운 사용 개인정보", "file": "설정 파일 편집",
    "agent": "에이전트 맡기기", "guide": "안내 설명서",
    "feature.system": "시스템 명령", "feature.controls": "소리 볼륨 밝기 와이파이 블루투스 마이크", "feature.caffeinate": "잠자기 방지", "feature.nightShift": "나이트 시프트 야간", "feature.spotify": "스포티파이",
    "feature.media": "재생 음악", "feature.folders": "폴더", "feature.processes": "프로세스 종료", "feature.calculator": "계산기 환율 단위",
    "feature.emoji": "이모지 기호", "feature.timers": "타이머", "feature.meetings": "회의 미팅 일정 캘린더", "feature.windows": "창 배치", "feature.warmAgent": "클로드 준비",
  ]
}

/// A length of time as people type it, and what follows it: "1h30m bread", "25분 녹차", "1시간 반", "90s", "25" (minutes).
enum Span {
  private static func unit(_ word: some StringProtocol) -> Double? {
    func look(_ s: String) -> Double? {
      switch s {
      case "h", "hr", "hrs", "hour", "hours", "시간": 3600
      case "m", "min", "mins", "minute", "minutes", "분": 60
      case "s", "sec", "secs", "second", "seconds", "초": 1
      default: nil
      }
    }
    let s = word.lowercased().precomposedStringWithCanonicalMapping
    return look(s) ?? Dubeolsik.keys(s).flatMap(look)
  }

  /// Units must get smaller, so "25m 5m break" is 25 minutes, then "5m break". Nil without a whole length of time.
  static func read(_ typed: some StringProtocol, longest: Int = 7 * 86_400) -> (seconds: Int, rest: String)? {
    func digit(_ c: Character?) -> Bool { c.map { $0.isASCII && $0.isNumber } ?? false }
    let text = String(typed)[...]
    var rest = text, total = 0.0, last = Double.infinity
    while true {
      let next = rest.drop(while: \.isWhitespace), digits = next.prefix { digit($0) || $0 == "." }
      guard digit(digits.first), digit(digits.last), let value = Double(digits) else { break }
      let tail = text[digits.endIndex...], spaced = tail.first?.isWhitespace ?? true
      let word = tail.drop(while: \.isWhitespace).prefix(while: \.isLetter), after = text[word.endIndex...]
      if let scale = unit(word), (after.first?.isWhitespace ?? true) || (!spaced && digit(after.first)) {
        guard scale < last else { break }
        total += value * scale
        (last, rest) = (scale, after)
      } else {
        // A bare number is minutes, alone or after hours ("1h30").
        if spaced, last == .infinity || (last == 3600 && value < 60) { (total, last, rest) = (total + value * 60, 60, tail) }
        break
      }
    }
    guard rest.first?.isWhitespace ?? true else { return nil }  // it runs into other text: "1h2o"
    var label = rest.trimmingCharacters(in: .whitespacesAndNewlines)
    if last.isFinite, last > 1, label == "반" || label.hasPrefix("반 ") {  // an hour and a half
      total += last / 2
      label = label.dropFirst().trimmingCharacters(in: .whitespaces)
    }
    let seconds = total.rounded()
    guard seconds >= 1, seconds <= Double(longest) else { return nil }
    return (Int(seconds), label)
  }

  /// "2 h", "90 min", "1 min 30 s"
  static func words(_ seconds: Int) -> String {
    if seconds % 3600 == 0 { return "\(seconds / 3600) h" }
    if seconds % 60 == 0 { return "\(seconds / 60) min" }
    return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min \(seconds % 60) s"
  }
}

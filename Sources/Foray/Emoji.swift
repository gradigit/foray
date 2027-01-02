import Catalog
import Foundation

/// Offline emoji search in English and Korean. Type ":" and a word.
enum Emoji {
  /// ":fire", ": fire", ":fire:", "emoji fire" and "이모지 불" → what to look for. nil for anything else.
  static func query(in text: String) -> String? {
    guard text.hasPrefix(":") else { return Korean.after(["emoji", "이모지"], in: text) }
    return String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
  }

  /// Best match first. An empty query lists popular emoji.
  static func search(_ query: String) -> [Command] { search(query, layouts: true) }

  /// `layouts`: also match words typed with the other keyboard layout on.
  static func search(_ query: String, layouts: Bool) -> [Command] {
    index.search(normalized(query), layouts: layouts, limit: 128)
  }

  /// 4 MB and 30 ms to build, so it is made in the background at the first ":" and given back after the launcher closed.
  private static var made: Index?
  private static let lock = NSLock()
  private static var index: Index { lock.withLock { if made == nil { made = Index() }; return made! } }
  private static var making = false, forget: DispatchWorkItem?
  /// Whether a search answers at once. If not, it gets ready and says when.
  static func ready(_ then: @escaping () -> Void) -> Bool {
    forget?.cancel()
    if lock.withLock({ made != nil }) { return true }
    guard !making else { return false }
    making = true
    DispatchQueue.global(qos: .userInteractive).async {
      _ = index
      DispatchQueue.main.async { making = false; then() }
    }
    return false
  }
  static func closed() {
    forget?.cancel()
    guard !making, lock.withLock({ made != nil }) else { return }
    let work = DispatchWorkItem { lock.withLock { made = nil } }
    forget = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
  }

  /// Same folding as `normal` in scripts/emoji.py.
  static func normalized(_ text: String) -> String {
    let folded = text.precomposedStringWithCanonicalMapping.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    var out = ""
    let characters = Array(folded)
    for (i, c) in characters.enumerated() {
      if "\"'“”‘’()&\\".contains(c) { continue }
      // Keep the sign in "-1".
      let sign =
        c == "-" && (out.isEmpty || out.last == " ") && i + 1 < characters.count
        && characters[i + 1].isNumber
      if !sign, c.isWhitespace || "-_:,./|".contains(c) {
        if !out.isEmpty && out.last != " " { out.append(" ") }
      } else {
        out.append(c)
      }
    }
    if out.last == " " { out.removeLast() }
    return out
  }

  // MARK: Tuning. Edit these two lists by hand.

  /// Common picks, most used first. Breaks ties and lifts near matches.
  static let popular = """
    😂 ❤️ 🤣 👍 😭 🙏 😘 🥰 😍 😊 🎉 😁 💕 🥺 😅 🔥 🤦 🤷 🙄 😆 🤗 😉 🎂 🤔 👏 🙂 😳 🥳 😎 👌 ✅ 👀 💜 😔 💪 ✨ 💖 🚀 😋 😏 \
    😢 👉 💗 😩 💯 🌹 💞 🎈 💙 😃 😡 💐 😜 🙈 🤞 😄 🤤 🙌 🤪 😀 💋 💀 👇 💔 😌 💓 🤩 🙃 😬 😱 😴 🤭 😐 😒 😇 🌸 😈 🎶 ✌️ 🎊 \
    🥵 😞 💚 ☀️ 🖤 💰 👑 🎁 💥 🙋 ☹️ 😑 🥴 👈 💩 👋 🤮 😤 🤢 🌟 ❌ ⚠️ 💡 ❗ ❓ 😥 🌈 💛 😝 😫 😲 🔴 🌻 🤯 💃 👊 🤬 🏃 😕 ⚡ \
    ☕ 🍀 💦 ⭐ 🦋 🤨 🌺 🌷 💝 💤 🤝 🐶 🐱 🐰 😓 💘 🍻 🍺 😟 🧐 😠 🤠 😻 🌙 😛 🤙 🙊 👎 🫡 🫠 🫶 😮 🥲 💻 📱 📌 🔗 📎 📅 📈 📉 📊 \
    🔒 🔑 🐛 🔧 ⚙️ 📝 ✏️ 📧 📞 ⏰ ⏳ 🏆 🎯 🤖 🧠 ➡️ ⬅️ ⬆️ ⬇️ ✔️ 🍕 🍷 🍔 🍜 🏠 🚗 ✈️ 🚨 🛑 🌊 🌧️ ❄️ 🎵 💬 🇰🇷 🇺🇸
    """.split(whereSeparator: \.isWhitespace).map(String.init)

  /// Extra words that should find an emoji as strongly as its own name.
  static let synonyms: [(emoji: String, words: String)] = [
    ("😂", "crying laughing|laugh|lol|haha|funny|웃음|웃겨|ㅋㅋ|ㅋㅋㅋ"), ("🤣", "rofl|lmao|빵터짐|ㅋㅋㅋㅋ"),
    ("😊", "happy|행복|기쁨|미소|ㅎㅎ"), ("😢", "sad|슬픔|슬퍼"),
    ("😭", "crying|울음|ㅠㅠ|ㅜㅜ|ㅠㅠㅠ|ㅜㅜㅜ"), ("❤️", "love|heart|하트|사랑"), ("🥺", "puppy eyes|불쌍"),
    ("👍", "lgtm|yes|good|like|thumb|좋아|좋아요|최고|따봉|엄지|굿"), ("👎", "dislike|bad|싫어|별로"),
    ("👌", "ok|okay|오케이|오키|ㅇㅋ"), ("🙏", "thanks|thank you|please|pray|감사|고마워|부탁|제발"),
    ("🎉", "party|congrats|congratulations|celebrate|축하|파티"), ("🎄", "christmas|xmas|크리스마스"), ("🎂", "birthday|bday|cake|생일|케이크"),
    ("👏", "clap|applause|bravo|박수|짝짝"), ("👀", "look|눈"), ("❄️", "snow|눈"), ("🔥", "hot|lit|불"),
    ("✅", "check|done|complete|체크|완료|확인"), ("❌", "x|no|wrong|cancel|엑스|취소|아니"),
    ("⚠️", "warning|경고|주의"), ("💡", "idea|bulb|아이디어"), ("🚀", "launch|ship|출시|배포"),
    ("💪", "strong|muscle|힘|근육|파이팅|화이팅"), ("🤔", "think|hmm|생각|고민|흠"),
    ("🤷", "idk|몰라|글쎄"), ("😎", "cool|멋져"), ("😡", "mad|rage|화남|화나|분노"),
    ("😱", "scared|shock|무서워|헉"), ("😮", "wow|surprised|놀람|와"),
    ("😴", "sleep|sleepy|졸려|잠"), ("👋", "wave|hi|hello|bye|안녕"),
    ("🐶", "dog|puppy|개|강아지"), ("🐱", "cat|고양이"), ("☀️", "sun|해|태양"), ("🌙", "moon|달"),
    ("⭐", "star|별"), ("✨", "sparkle|magic|반짝"), ("🌧️", "rain|비"), ("🌊", "ocean|sea|파도|바다"),
    ("🌸", "flower|꽃"), ("☕", "coffee|커피"), ("🍺", "beer|맥주"), ("🍻", "cheers|건배"),
    ("💰", "money|돈"), ("💻", "computer|laptop|컴퓨터|노트북"),
    ("📱", "phone|mobile|폰|핸드폰|휴대폰"), ("📞", "call|전화"), ("📧", "email|mail|메일|이메일"),
    ("📅", "calendar|date|달력|일정|캘린더"), ("📌", "pin|핀|고정"), ("🔗", "link|링크"),
    ("🔒", "lock|잠금"), ("🔑", "key|열쇠|키"), ("📎", "clip|attachment|첨부"), ("📝", "note|memo|메모|노트"),
    ("🐛", "bug|버그|벌레"), ("🔧", "fix|수리"), ("⚙️", "settings|설정"), ("🤖", "ai|bot|로봇"),
    ("📈", "stock|growth|상승|주식"), ("📉", "하락"), ("📊", "chart|graph|차트|그래프"),
    ("⏰", "time|clock|alarm|시간|알람|시계"), ("⏳", "wait|대기|기다려"),
    ("➡️", "arrow|right|화살표|오른쪽"), ("⬅️", "left|왼쪽"), ("⬆️", "up|위"), ("⬇️", "down|아래"),
    ("❓", "question|?|질문|물음표"), ("❗", "exclamation|!|느낌표"), ("💬", "chat|comment|채팅|댓글"),
    ("🇰🇷", "korea|한국|대한민국|태극기"), ("🇺🇸", "usa|america|미국"), ("💩", "shit|똥"), ("💀", "dead|죽음|해골"),
    ("🤝", "deal|악수"), ("🫡", "salute|경례|충성|넵"), ("🏠", "home|house|집"), ("🚗", "car|차|자동차"),
    ("✈️", "plane|flight|비행기"), ("🎁", "gift|present|선물"), ("🎵", "music|song|음악|노래"),
    ("💔", "heartbreak|이별"), ("🤯", "mind blown"), ("🏆", "win|우승"), ("🎯", "goal|목표"),
  ]

  // MARK: Matching

  private typealias Letters = [UInt32]
  private static func letters(_ s: some StringProtocol) -> Letters { s.unicodeScalars.map(\.value) }

  private struct Index {
    /// A distinct word or space-free phrase, with every emoji it describes.
    /// `cost` is 0 for a whole name, 46 inside a name, 55 for a whole keyword
    /// and 65 inside a keyword phrase. Popularity spans 45, so an exact name
    /// always beats a popular near match.
    struct Word {
      let text: Letters
      /// Physical keys of a Korean word.
      let keys: Letters?
      var uses: [(emoji: Int, cost: Int)]
    }
    private var items = [Command]()
    private var words = [Word]()
    /// 0...40 for popular emoji in order, 45 for the rest. Flags win ties, so a
    /// country name finds its flag.
    private var rarity = [Int]()
    private var browse = [Int]()

    init() {
      let extra = Dictionary(uniqueKeysWithValues: Emoji.synonyms.map { ($0.emoji, $0.words) })
      let rank = Dictionary(
        uniqueKeysWithValues: Emoji.popular.enumerated().map { ($1, $0 * 40 / Emoji.popular.count) })
      var place = [Substring: Int]()
      var position = [String: Int]()
      for row in emojiData.split(separator: "\n") {
        let cells = row.split(separator: "\t", omittingEmptySubsequences: false)
        let emoji = String(cells[0])
        let names = (extra[emoji]?.split(separator: "|") ?? []) + cells[2].split(separator: "|")
        let keywords = cells[3].split(separator: "|")
        let i = items.count
        position[emoji] = i
        items.append(
          Command(emoji + "  " + cells[1], copyTargetPrefix + emoji, aliases: (names + keywords).map(String.init)))
        let flag = emoji.unicodeScalars.first.map { (0x1F1E6...0x1F1FF).contains($0.value) } ?? false
        rarity.append(rank[emoji] ?? (flag ? 44 : 45))
        func add(_ word: Substring, _ cost: Int) {
          if let at = place[word] {
            words[at].uses.append((i, cost))
          } else {
            place[word] = words.count
            words.append(
              Word(
                text: Emoji.letters(word), keys: Dubeolsik.keys(String(word)).map(Emoji.letters),
                uses: [(i, cost)]))
          }
        }
        for (phrases, whole, part) in [(names, 0, 46), (keywords, 55, 65)] {
          for phrase in phrases {
            let parts = phrase.split(separator: " ")
            add(parts.count == 1 ? phrase : Substring(parts.joined()), whole)
            if parts.count > 1 { for word in parts { add(word, part) } }
          }
        }
      }
      browse = Emoji.popular.compactMap { position[$0] }
    }

    func search(_ query: String, layouts: Bool, limit: Int) -> [Command] {
      let parts = query.split(separator: " ")
      guard !parts.isEmpty else { return browse.prefix(limit).map { items[$0] } }
      // The whole phrase, or every word in any order.
      var best = costs(parts.joined(), layouts)
      if parts.count > 1 {
        var total: [Int: Int]?
        for part in parts {
          let next = costs(String(part), layouts)
          total = total.map { old in
            old.reduce(into: [:]) { sum, one in
              if let more = next[one.key] { sum[one.key] = one.value + more }
            }
          } ?? next
        }
        for (i, sum) in total ?? [:] { best[i] = min(best[i] ?? .max, sum / parts.count + 5) }
      }
      return best.map { (cost: $1 + rarity[$0], emoji: $0) }.sorted { $0 < $1 }.prefix(limit)
        .map { items[$0.emoji] }
    }

    /// The cheapest way each emoji matches one word.
    private func costs(_ word: String, _ layouts: Bool) -> [Int: Int] {
      let q = Emoji.letters(word)
      let typed = Dubeolsik.keys(word).map(Emoji.letters)
      var out = [Int: Int]()
      func collect(_ match: (Word) -> Int?) {
        for word in words {
          guard let extra = match(word) else { continue }
          for use in word.uses { out[use.emoji] = min(out[use.emoji] ?? .max, use.cost + extra) }
        }
      }
      collect { word in
        if word.text.starts(with: q) { return word.text.count == q.count ? 0 : 50 }
        if let typed {
          // Half-typed syllables: 핱 on the way to 하트.
          if let keys = word.keys {
            if keys.starts(with: typed) { return 52 }
          } else if layouts, typed.count > 1, word.text.starts(with: typed) {
            return word.text.count == typed.count ? 25 : 65
          }
        } else if layouts, q.count > 1, let keys = word.keys, keys.starts(with: q) {
          return keys.count == q.count ? 45 : 80
        }
        // Inside a longer word: cupcake, 생일케이크.
        if q.count >= (typed == nil ? 3 : 1), word.text.count > q.count, Self.contains(word.text, q) {
          return 75
        }
        return nil
      }
      guard out.isEmpty else { return out }
      // Nothing fits: allow a word ending (축하해, laughing) or one typo.
      collect { word in
        let known = word.text.count
        if known >= (word.keys == nil ? 4 : 2), q.starts(with: word.text) { return 90 + q.count - known }
        if q.count >= 4, abs(known - q.count) <= 1, oneEdit(q, word.text) { return 100 }
        return nil
      }
      return out
    }

    private static func contains(_ text: Letters, _ part: Letters) -> Bool {
      for i in 1...(text.count - part.count) where text[i] == part[0] {
        if text[i...].starts(with: part) { return true }
      }
      return false
    }
  }
}

import Catalog
import XCTest

@testable import Foray

final class AddressTests: XCTestCase {
  func testAddresses() {
    for (text, expected) in [
      ("https://github.com/pulls", "https://github.com/pulls"),
      ("HTTP://Example.com/Path", "http://example.com/Path"),
      ("  github.com \n", "https://github.com"),
      ("GitHub.com/Foo", "https://github.com/Foo"),
      ("news.ycombinator.com/item?id=1#c", "https://news.ycombinator.com/item?id=1#c"),
      ("google.com?q=a", "https://google.com?q=a"),
      ("docs.rs", "https://docs.rs"),
      ("medium.com/@user", "https://medium.com/@user"),
      ("example.com:8080/x", "https://example.com:8080/x"),
      ("example.com:443", "https://example.com:443"),
      ("localhost", "http://localhost"),
      ("localhost:3000", "http://localhost:3000"),
      ("Localhost:5173/app?x=1#/route", "http://localhost:5173/app?x=1#/route"),
      ("https://localhost:8443", "https://localhost:8443"),
      ("app.localhost:3000", "http://app.localhost:3000"),
      ("my-mac.local:8000", "http://my-mac.local:8000"),
      ("127.0.0.1:8080", "http://127.0.0.1:8080"),
      ("192.168.0.10", "http://192.168.0.10"),
      ("[::1]:3000/x", "http://[::1]:3000/x"),
      ("http://devbox:3000", "http://devbox:3000"),
      ("devbox:3000", "http://devbox:3000"),
      ("DevBox:3000/admin", "http://devbox:3000/admin"),
      ("api:8080/health", "http://api:8080/health"),
      ("my_app:80", "http://my_app:80"),
      ("nas:443", "https://nas:443"),
      ("linear.app", "https://linear.app"),
      ("My.vercel.app", "https://my.vercel.app"),
      ("Linear.app/team", "https://linear.app/team"),
      ("bun.sh", "https://bun.sh"),
      ("lib.rs", "https://lib.rs"),
      ("main.rs/x", "https://main.rs/x"),
      ("github.com/search?q=two words", "https://github.com/search?q=two%20words"),
      ("http://localhost:3000/My File.pdf", "http://localhost:3000/My%20File.pdf"),
      ("https://user:Pass@example.com/", "https://user:Pass@example.com/"),
      ("네이버.한국", "https://xn--950bt9s8xi.xn--3e0b707e"),
      ("readme.md/docs", "https://readme.md/docs"),
      ("www.example.zip", "https://www.example.zip"),
      ("https://readme.md", "https://readme.md"),
      // Existing escapes survive next to characters that need encoding.
      ("ko.wikipedia.org/wiki/a%20b/한", "https://ko.wikipedia.org/wiki/a%20b/%ED%95%9C"),
      ("네이버.한국/a%20b", "https://xn--950bt9s8xi.xn--3e0b707e/a%20b"),
      ("localhost:3000/?q=two words", "http://localhost:3000/?q=two%20words"),
      ("a.com/100%#x#y", "https://a.com/100%25#x%23y"),
      ("localhost:3000/{query}", "http://localhost:3000/%7Bquery%7D"),
    ] {
      XCTAssertEqual(typedURL(text)?.absoluteString, expected, text)
    }
  }

  func testSearches() {
    for text in [
      "", " ", ".", "...", "slack", "chat gpt", "local", "localhosts", "한글", "님차", "안녕.하세요",
      "/invoice", "/github.com", "?report", "?github.com", "gh foray", "gh github.com",
      "github.com is down", "https://github.com is down", "http", "http:", "https://", "https://.",
      "README.md", "main.py", "main.py:42", "archive.zip", "node.js", "Package.swift", "index.html",
      "id_rsa.pub", "budget.pdf", ".env.local", "e.g.", "a..com", "-a.com", ".com",
      "3.14", "1.2.3", "v1.2.3", "256.1.1.1", "12:30", "3000:3000", "Makefile:42",
      "devbox", "devbox/admin", "devbox:99999", "me@devbox:3000", "메모:2024", "Safari.app",
      "Calendar.app", "main.rs", "main.rs:4200", "install.sh", "github.com/foo is down",
      "localhost:3000/foo is down", "localhost:", "localhost:abc",
      "localhost:0", "localhost:70000", "[zz]:3000", "::1", "me@example.com", "mailto:me@example.com",
      "git@github.com:a/b.git", "github.com:a/b", "file:///etc/hosts", "ftp://example.com",
      "javascript:alert(1)", "javascript://example.com", "and/or", "~/Projects", "a@localhost",
    ] {
      XCTAssertNil(typedURL(text), text)
    }
  }
}

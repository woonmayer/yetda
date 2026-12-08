import XCTest
@testable import YetdaCore

/// Human-chosen passwords: plain words are only recognizable by their label,
/// so these rules lean on context (label, command, flag) rather than
/// randomness. Each rule has cases it must hide and look-alikes it must leave.
final class PasswordRuleTests: XCTestCase {
    private func secrets(_ text: String) -> [String] {
        SecretDetector.secretRanges(in: text).map { String(text[$0]) }
    }

    // MARK: - Name fragments

    func test_pass_and_pw_as_name_segments() {
        XCTAssertEqual(secrets("DB_PASS=letmein2024"), ["letmein2024"])
        XCTAssertEqual(secrets("SMTP_PASS: mailpass"), ["mailpass"])
        XCTAssertEqual(secrets("MYSQL_PWD=rootroot"), ["rootroot"])
        XCTAssertEqual(secrets("ADMIN_PW=sunshine"), ["sunshine"])
        XCTAssertEqual(secrets("passphrase: correcthorse"), ["correcthorse"])
    }

    func test_pass_inside_other_words_is_not_a_label() {
        XCTAssertEqual(secrets("BYPASS_CACHE=enabled"), [])
        XCTAssertEqual(secrets("COMPASS_HEADING=northwest"), [])
        XCTAssertEqual(secrets("tests passed: 128"), [])
    }

    // MARK: - Quoted values

    func test_quoted_value_is_hidden_up_to_its_closing_quote() {
        XCTAssertEqual(secrets("pwd = 'correct horse battery'"), ["correct horse battery"])
        XCTAssertEqual(secrets(#"password: "two words""#), ["two words"])
    }

    // MARK: - Korean labels

    func test_korean_password_labels() {
        XCTAssertEqual(secrets("비밀번호: sunshine"), ["sunshine"])
        XCTAssertEqual(secrets("비밀번호：sunshine"), ["sunshine"]) // full-width colon
        XCTAssertEqual(secrets("비번 sunshine123"), ["sunshine123"])
        XCTAssertEqual(secrets("암호 = hunter22"), ["hunter22"])
        XCTAssertEqual(secrets("패스워드: qwer1234!"), ["qwer1234!"])
    }

    func test_korean_ui_text_is_left_alone() {
        XCTAssertEqual(secrets("비밀번호 찾기"), [])
        XCTAssertEqual(secrets("비밀번호를 입력하세요"), [])
        XCTAssertEqual(secrets("비밀번호: 8자 이상"), [])
        XCTAssertEqual(secrets("암호화 방식: AES-256"), [])
        XCTAssertEqual(secrets("암호학적으로 안전한 난수"), [])
    }

    // MARK: - Label, then a space

    func test_password_followed_by_a_value_without_separator() {
        XCTAssertEqual(secrets("login admin password hunter2"), ["hunter2"])
        XCTAssertEqual(secrets("machine api.example.com login bob password sunshine"), ["sunshine"])
        XCTAssertEqual(secrets("password P@ssw0rd"), ["P@ssw0rd"])
    }

    func test_password_in_prose_is_left_alone() {
        XCTAssertEqual(secrets("The password field must be at least 8 characters."), [])
        XCTAssertEqual(secrets("Enter your password below"), [])
        XCTAssertEqual(secrets("password reset link sent"), [])
        XCTAssertEqual(secrets("password (optional)"), [])
    }

    // MARK: - Command lines

    func test_mysql_attached_password_flag() {
        XCTAssertEqual(secrets("mysql -u root -psunshine"), ["sunshine"])
        XCTAssertEqual(secrets("mysqldump -h db -u app -pS3cret! shop"), ["S3cret!"])
        XCTAssertEqual(secrets("mysql -u root -p"), []) // prompts instead
    }

    func test_password_long_option() {
        XCTAssertEqual(secrets("psql --password=hunter22 app"), ["hunter22"])
        XCTAssertEqual(secrets("docker login --password hunter22 ghcr.io"), ["hunter22"])
        XCTAssertEqual(secrets("docker login --password-stdin"), [])
    }

    func test_curl_user_colon_password() {
        XCTAssertEqual(secrets("curl -u admin:sunshine https://api.example.com"), ["sunshine"])
        XCTAssertEqual(secrets("curl --user 'bob:two words' https://x.dev"), ["two words"])
        XCTAssertEqual(secrets("git push -u origin main:main"), [])
    }

    func test_other_password_flags() {
        XCTAssertEqual(secrets("sshpass -p hunter22 ssh pi@raspberrypi"), ["hunter22"])
        XCTAssertEqual(secrets("redis-cli -h cache -a sunshine ping"), ["sunshine"])
        XCTAssertEqual(secrets("docker login -u bob -p hunter22 registry.io"), ["hunter22"])
    }

    func test_shell_working_directory_is_not_a_password() {
        XCTAssertEqual(secrets("PWD=/Users/woon/Projects/yetda"), [])
        XCTAssertEqual(secrets("OLDPWD=~/Downloads"), [])
        XCTAssertEqual(secrets("$ pwd /Users/woon/Projects"), [])
        XCTAssertEqual(secrets("MYSQL_PWD=rootroot"), ["rootroot"])
    }

    // MARK: - Placeholders

    func test_more_placeholders_are_left_alone() {
        XCTAssertEqual(secrets("password=${DB_PASSWORD}"), [])
        XCTAssertEqual(secrets("API_KEY=your-api-key-here"), [])
        XCTAssertEqual(secrets("password: xxxxxxxx"), [])
        XCTAssertEqual(secrets("secret: aaaaaaaa"), [])
        XCTAssertEqual(secrets("mysql -u root -p${MYSQL_PWD}"), [])
    }
}

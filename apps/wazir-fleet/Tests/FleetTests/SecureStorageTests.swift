// SecureStorageTests.swift
import XCTest
@testable import Fleet

final class SecureStorageTests: XCTestCase {
    var storage: SecureStorage!
    let key = "test_key"
    let data = "hello".data(using: .utf8)!
    let encryptionKey = "0123456789abcdef0123456789abcdef".data(using: .utf8)!

    override func setUpWithError() throws {
        storage = try SecureStorage(databaseName: "test_secure_store.sqlite", encryptionKey: encryptionKey)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(atPath: storage.dbPath)
    }

    func testSetGet() throws {
        try storage.set(data, forKey: key)
        let retrieved = try storage.get(forKey: key)
        XCTAssertEqual(retrieved, data)
    }

    func testKeychainStoreRetrieve() throws {
        let secret = "supersecret".data(using: .utf8)!
        try SecureStorage.storeSecret(secret, forAccount: "unit_test_account")
        let fetched = try SecureStorage.retrieveSecret(forAccount: "unit_test_account")
        XCTAssertEqual(fetched, secret)
        // Clean up
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: "unit_test_account"]
        SecItemDelete(query as CFDictionary)
    }
}

import XCTest
import Security
import CryptoKit
@testable import Freelybase

final class Author: FreelyObject {
    override class var defaultTableName: String { "Author" }
    @objc dynamic var nickname: String = ""
}

final class Post: FreelyObject {
    override class var defaultTableName: String { "Post" }
    @objc dynamic var title: String = ""
    @objc dynamic var views: Int = 0
    @objc dynamic var cover: FreelyFile?
    @objc dynamic var location: FreelyGeoPoint?
    @objc dynamic var author: Author?
    @objc dynamic var courses: [Author] = []
    @objc dynamic var likes: FreelyRelation = FreelyRelation(itemType: Author.self)
}

final class FreelybaseSDKTests: XCTestCase {
    func testGeoDistanceAndParsing() {
        let beijing = FreelyGeoPoint(39.9042, 116.4074)
        let shanghai = FreelyGeoPoint(31.2304, 121.4737)
        let kilometers = beijing.distanceTo(shanghai)
        XCTAssertGreaterThan(kilometers, 1000)
        XCTAssertLessThan(kilometers, 1200)
        XCTAssertEqual(beijing.distanceTo(beijing), 0, accuracy: 0.0001)
        XCTAssertNil(FreelyGeoPoint.fromString("not-a-point"))
        XCTAssertNil(FreelyGeoPoint.fromMap(["latitude": 120.0, "longitude": 10.0]))
        let parsed = FreelyGeoPoint.fromString("39.9042,116.4074")
        XCTAssertEqual(parsed?.latitude ?? 0, beijing.latitude, accuracy: 0.0001)
        XCTAssertEqual(parsed?.longitude ?? 0, beijing.longitude, accuracy: 0.0001)
    }

    func testObjectSerializationAndHydration() {
        let post = Post()
        post.title = "hello"
        post.views = 3
        post.cover = FreelyFile.fromPath("/uploads/a.jpg")
        post.location = FreelyGeoPoint(1, 2)
        let author = Author()
        author.objectId = "u1"
        author.nickname = "ada"
        post.author = author
        let course = Author()
        course.objectId = "c1"
        post.courses = [course]
        let liked = Author()
        liked.objectId = "a1"
        post.likes.add(liked)

        let exported = post.toDataMap(relationSnapshot: ["likes": ["old"]])
        XCTAssertEqual(exported["title"] as? String, "hello")
        XCTAssertEqual(exported["views"] as? Int, 3)
        XCTAssertEqual(exported["cover"] as? String, "/uploads/a.jpg")
        XCTAssertEqual(exported["author"] as? String, "u1")
        XCTAssertEqual(exported["courses"] as? [String], ["c1"])
        XCTAssertEqual(exported["likes"] as? [String], ["old", "a1"])
        let location = exported["location"] as? [String: Double]
        XCTAssertEqual(location?["latitude"] ?? -1, 1, accuracy: 0.0001)
        XCTAssertEqual(location?["longitude"] ?? -1, 2, accuracy: 0.0001)

        let loaded = Post()
        loaded.fillFromResponse([
            "object_id": "p1",
            "created_at": "2026-01-01T00:00:00Z",
            "updated_at": "2026-01-02T00:00:00Z",
            "data": [
                "title": "hello",
                "views": 3,
                "cover": "/uploads/a.jpg",
                "location": ["latitude": 1.0, "longitude": 2.0],
                "author": "u1",
                "courses": [["object_id": "c1", "nickname": "n"]]
            ]
        ])
        XCTAssertEqual(loaded.objectId, "p1")
        XCTAssertEqual(loaded.createdAt, "2026-01-01T00:00:00Z")
        XCTAssertEqual(loaded.title, "hello")
        XCTAssertEqual(loaded.views, 3)
        XCTAssertEqual(loaded.cover?.path, "/uploads/a.jpg")
        XCTAssertEqual(loaded.location?.latitude, 1)
        XCTAssertEqual(loaded.author?.objectId, "u1")
        XCTAssertEqual(loaded.courses.count, 1)
        XCTAssertEqual(loaded.courses.first?.objectId, "c1")
        XCTAssertEqual(loaded.courses.first?.nickname, "n")
    }

    func testQueryBody() {
        let author = Author()
        author.objectId = "u1"
        let query = FreelyQuery(Post.self)
            .equalTo("author", author)
            .greaterThan("views", 1)
            .exists("title")
            .order("-createdAt")
            .skip(2)
            .limit(10)
            .include("author")
            .select("title")
        let body = query.buildBody()
        XCTAssertEqual(body["skip"] as? Int, 2)
        XCTAssertEqual(body["limit"] as? Int, 10)
        XCTAssertEqual(body["count"] as? Bool, false)
        XCTAssertEqual(body["order_by"] as? String, "-createdAt")
        XCTAssertEqual(body["include"] as? [String], ["author"])
        XCTAssertEqual(body["keys"] as? [String], ["title"])
        let whereList = body["where"] as? [[String: Any]] ?? []
        XCTAssertEqual(whereList.count, 3)
        XCTAssertEqual(whereList[0]["value"] as? String, "u1")
        XCTAssertEqual(whereList[2]["op"] as? String, "exists")
        XCTAssertNil(whereList[2]["value"])
    }

    func testWebhookMapping() {
        let event = FreelyWebhookEvent.fromMap([
            "log_id": 12,
            "endpoint_id": 3,
            "endpoint_path": "alipay-notify",
            "request_method": "POST",
            "request_path": "/webhook/app/alipay-notify",
            "request_headers": ["x-sign": "abc"],
            "request_query": ["a": "1"],
            "request_body": ["trade_no": "t1"],
            "status": "processed",
            "stored_object_id": "obj1",
            "is_test": false
        ])
        XCTAssertEqual(event.logId, 12)
        XCTAssertEqual(event.endpointPath, "alipay-notify")
        XCTAssertEqual(event.bodyAsMap["trade_no"] as? String, "t1")
        XCTAssertTrue(event.isProcessed)
        XCTAssertFalse(event.isTest)
        XCTAssertTrue(event.bodyAsString.contains("trade_no"))
    }

    func testUserSessionRestore() {
        Freelybase.initialize(appKey: "unit-test", enableEncryption: false)
        Freelybase.setToken("token-1")
        let user = FreelyUser()
        user.objectId = "u1"
        user.username = "ada"
        user.email = "ada@example.com"
        user.persistSession()
        let restored = FreelyUser.restoreCurrentUser()
        XCTAssertEqual(restored?.objectId, "u1")
        XCTAssertEqual(restored?.username, "ada")
        XCTAssertEqual(restored?.email, "ada@example.com")
        FreelyUser.logout()
        XCTAssertNil(FreelyUser.restoreCurrentUser())
        XCTAssertFalse(Freelybase.isLoggedIn())
    }

    func testQueryCacheAndResultMap() {
        QueryCache.clear()
        QueryCache.put("k", data: [["object_id": "1"]])
        XCTAssertEqual((QueryCache.get("k", maxAgeMs: 1000)?.first as? [String: Any])?["object_id"] as? String, "1")
        QueryCache.clear()
        XCTAssertNil(QueryCache.get("k", maxAgeMs: 1000))

        let mapped = FreelyResult.success(2).map { $0 * 3 }
        XCTAssertEqual(mapped.getOrNull(), 6)
        let failed = FreelyResult<Int>.failure(FreelyException("x")).map { $0 * 3 }
        XCTAssertTrue(failed.isFailure)
    }

    func testEncryptionRoundTrip() throws {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let publicKey = SecKeyCopyPublicKey(privateKey),
              let pkcs1 = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            XCTFail("无法生成 RSA 密钥")
            return
        }
        let pem = """
        -----BEGIN RSA PUBLIC KEY-----
        \(pkcs1.base64EncodedString())
        -----END RSA PUBLIC KEY-----
        """
        try CryptoManager.setPublicKeyPem(pem)
        XCTAssertTrue(CryptoManager.isReady())
        let plain = "{\"a\":1}"
        let method = "POST"
        let path = "/public/apps/x/classes/Post"
        let sealed = try CryptoManager.encryptRequest(plain, method: method, path: path)
        guard let ek = Data(base64Encoded: sealed.envelope["ek"] ?? ""),
              let iv = Data(base64Encoded: sealed.envelope["iv"] ?? ""),
              let combined = Data(base64Encoded: sealed.envelope["ct"] ?? "") else {
            XCTFail("信封不是合法 Base64")
            return
        }
        guard let aesData = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionOAEPSHA256, ek as CFData, &error) as Data? else {
            XCTFail("RSA 解密 AES 密钥失败")
            return
        }
        let nonce = try AES.GCM.Nonce(data: iv)
        let box = try AES.GCM.SealedBox(
            nonce: nonce,
            ciphertext: Data(combined.prefix(combined.count - 16)),
            tag: Data(combined.suffix(16))
        )
        let opened = try AES.GCM.open(box, using: SymmetricKey(data: aesData), authenticating: Data("\(method):\(path)".utf8))
        XCTAssertEqual(String(data: opened, encoding: .utf8), plain)

        let responseNonce = AES.GCM.Nonce()
        let response = try AES.GCM.seal(Data(plain.utf8), using: SymmetricKey(data: aesData), nonce: responseNonce, authenticating: Data("\(method):\(path):resp".utf8))
        let responseEnvelope = [
            "iv": Data(responseNonce).base64EncodedString(),
            "ct": (response.ciphertext + response.tag).base64EncodedString()
        ]
        let decoded = try CryptoManager.decryptResponse(responseEnvelope, aesKey: SymmetricKey(data: aesData), method: method, path: path)
        XCTAssertEqual(decoded, plain)
    }
}

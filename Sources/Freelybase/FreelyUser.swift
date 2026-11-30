import Foundation

/// 用户与会话。自定义用户继承此类，并给扩展字段加上 `@objc dynamic`。
open class FreelyUser: FreelyObject {
    public override class var defaultTableName: String { "_User" }

    @objc dynamic public var username: String = ""
    @objc dynamic public var email: String = ""
    @objc dynamic public var mobile: String = ""
    @objc dynamic public var password: String = ""

    private static let profileSkip: Set<String> = [
        "username", "email", "mobile", "password",
        "objectId", "createdAt", "updatedAt", "tableName", "data"
    ]
    static let defaultCacheAgeMs = 5 * 60 * 1000

    public func signUpByEmail(_ emailCode: String) -> FreelyCall<FreelyUser> {
        freelyCall {
            if self.email.isEmpty {
                throw FreelyException("email 不能为空", statusCode: FreelyException.INVALID_PARAMETER)
            }
            if self.password.isEmpty {
                throw FreelyException("password 不能为空", statusCode: FreelyException.INVALID_PARAMETER)
            }
            var body: [String: Any] = [
                "email": self.email,
                "password": self.password,
                "email_code": emailCode
            ]
            if !self.username.isEmpty { body["username"] = self.username }
            let response = try await HttpClient.post("/public/apps/\(Freelybase.shared.appKey)/auth/register", body: body)
            try self.applyAuthResponse(response)
            return self
        }
    }

    public func signUpBySms(_ smsCode: String) -> FreelyCall<FreelyUser> {
        freelyCall {
            if self.mobile.isEmpty {
                throw FreelyException("mobile 不能为空", statusCode: FreelyException.INVALID_PARAMETER)
            }
            if self.password.isEmpty {
                throw FreelyException("password 不能为空", statusCode: FreelyException.INVALID_PARAMETER)
            }
            var body: [String: Any] = [
                "phone": self.mobile,
                "password": self.password,
                "sms_code": smsCode
            ]
            if !self.username.isEmpty { body["username"] = self.username }
            let response = try await HttpClient.post("/public/apps/\(Freelybase.shared.appKey)/auth/sms/register", body: body)
            try self.applyAuthResponse(response)
            return self
        }
    }

    public func signUpByUsername() -> FreelyCall<FreelyUser> {
        freelyCall {
            if self.username.isEmpty {
                throw FreelyException("username 不能为空", statusCode: FreelyException.INVALID_PARAMETER)
            }
            if self.password.isEmpty {
                throw FreelyException("password 不能为空", statusCode: FreelyException.INVALID_PARAMETER)
            }
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/register/username",
                body: ["username": self.username, "password": self.password]
            )
            try self.applyAuthResponse(response)
            return self
        }
    }

    public func updateProfile() -> FreelyCall<Void> {
        freelyCall {
            var base: [String: Any] = [:]
            if !self.username.isEmpty { base["username"] = self.username }
            if !self.email.isEmpty { base["email"] = self.email }
            if !base.isEmpty {
                let response = try await HttpClient.put("/public/apps/\(Freelybase.shared.appKey)/auth/me", body: base)
                if response["username"] != nil { self.username = FBValue.string(response["username"]) }
                if response["email"] != nil { self.email = FBValue.string(response["email"]) }
            }
            let custom = self.customFields()
            if !custom.isEmpty, !self.objectId.isEmpty {
                _ = try await HttpClient.put(
                    "/public/apps/\(Freelybase.shared.appKey)/classes/_User/\(self.objectId)",
                    body: ["data": custom]
                )
            }
            self.persistSession()
        }
    }

    public func changePassword(_ currentPassword: String, _ newPassword: String) -> FreelyCall<Void> {
        freelyCall {
            _ = try await HttpClient.put(
                "/public/apps/\(Freelybase.shared.appKey)/auth/password",
                body: ["current_password": currentPassword, "new_password": newPassword]
            )
        }
    }

    public func resetPassword(emailCode: String, newPassword: String) -> FreelyCall<Void> {
        freelyCall {
            if self.email.isEmpty {
                throw FreelyException("email 不能为空", statusCode: FreelyException.INVALID_PARAMETER)
            }
            _ = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/password/reset",
                body: ["email": self.email, "email_code": emailCode, "new_password": newPassword]
            )
        }
    }

    public func resetPasswordBySms(smsCode: String, newPassword: String) -> FreelyCall<Void> {
        freelyCall {
            if self.mobile.isEmpty {
                throw FreelyException("mobile 不能为空", statusCode: FreelyException.INVALID_PARAMETER)
            }
            _ = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/password/reset-by-sms",
                body: ["phone": self.mobile, "sms_code": smsCode, "new_password": newPassword]
            )
        }
    }

    public func deleteAccount() -> FreelyCall<Void> {
        FreelyUser.deleteCurrentUser()
    }

    func customFields() -> [String: Any] {
        toDataMap().filter { !Self.profileSkip.contains($0.key) }
    }

    func applyAuthResponse(_ response: [String: Any]) throws {
        let token = FBValue.string(response["access_token"])
        if token.isEmpty {
            throw FreelyException("认证响应缺少 access_token")
        }
        Freelybase.shared.setToken(token)
        let userMap = response["user"] as? [String: Any] ?? [:]
        if userMap["data"] is [String: Any] {
            fillFromResponse(userMap)
        }
        objectId = FBValue.string(userMap["object_id"])
        if userMap["created_at"] != nil { createdAt = FBValue.string(userMap["created_at"]) }
        if userMap["updated_at"] != nil { updatedAt = FBValue.string(userMap["updated_at"]) }
        username = FBValue.string(userMap["username"])
        email = FBValue.string(userMap["email"])
        mobile = FBValue.string(userMap["mobile"])
        persistSession()
    }

    func persistSession() {
        var payload = customFields()
        payload["username"] = username
        payload["email"] = email
        payload["mobile"] = mobile
        let map: [String: Any] = [
            "object_id": objectId,
            "created_at": createdAt,
            "updated_at": updatedAt,
            "data": payload
        ]
        if let data = try? FBJSON.data(from: map), let json = String(data: data, encoding: .utf8) {
            Freelybase.shared.saveUserJSON(json)
        }
    }

    public static func sendEmailCode(_ email: String) -> FreelyCall<String> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/password/send-code",
                body: ["email": email]
            )
            let detail = FBValue.string(response["detail"])
            return detail.isEmpty ? "验证码已发送" : detail
        }
    }

    public static func sendSmsCode(_ phone: String) -> FreelyCall<String> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/sms/send-code",
                body: ["phone": phone]
            )
            let detail = FBValue.string(response["detail"])
            return detail.isEmpty ? "验证码已发送" : detail
        }
    }

    public static func verifyEmailCode(_ email: String, _ emailCode: String) -> FreelyCall<Bool> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/email-code/verify",
                body: ["email": email, "email_code": emailCode]
            )
            return FBValue.bool(response["verified"])
        }
    }

    public static func verifySmsCode(_ phone: String, _ smsCode: String) -> FreelyCall<Bool> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/sms/verify",
                body: ["phone": phone, "sms_code": smsCode]
            )
            return FBValue.bool(response["verified"])
        }
    }

    public static func login(_ account: String, _ password: String) -> FreelyCall<FreelyUser> {
        login(account, password, as: FreelyUser.self)
    }

    public static func login<T: FreelyUser>(_ account: String, _ password: String, as type: T.Type) -> FreelyCall<T> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/login",
                body: ["account": account, "password": password]
            )
            return try parseAuth(type, response: response)
        }
    }

    public static func loginWithUsername(_ username: String, _ password: String) -> FreelyCall<FreelyUser> {
        login(username, password)
    }

    public static func loginWithUsername<T: FreelyUser>(_ username: String, _ password: String, as type: T.Type) -> FreelyCall<T> {
        login(username, password, as: type)
    }

    public static func loginWithPhone(_ phone: String, _ password: String) -> FreelyCall<FreelyUser> {
        login(phone, password)
    }

    public static func loginWithPhone<T: FreelyUser>(_ phone: String, _ password: String, as type: T.Type) -> FreelyCall<T> {
        login(phone, password, as: type)
    }

    public static func loginWithEmail(_ email: String, _ password: String) -> FreelyCall<FreelyUser> {
        login(email, password)
    }

    public static func loginWithEmail<T: FreelyUser>(_ email: String, _ password: String, as type: T.Type) -> FreelyCall<T> {
        login(email, password, as: type)
    }

    public static func loginWithEmailCode(_ email: String, _ emailCode: String) -> FreelyCall<FreelyUser> {
        loginWithEmailCode(email, emailCode, as: FreelyUser.self)
    }

    public static func loginWithEmailCode<T: FreelyUser>(_ email: String, _ emailCode: String, as type: T.Type) -> FreelyCall<T> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/login/email-code",
                body: ["email": email, "email_code": emailCode]
            )
            return try parseAuth(type, response: response)
        }
    }

    public static func loginWithSmsCode(_ phone: String, _ smsCode: String) -> FreelyCall<FreelyUser> {
        loginWithSmsCode(phone, smsCode, as: FreelyUser.self)
    }

    public static func loginWithSmsCode<T: FreelyUser>(_ phone: String, _ smsCode: String, as type: T.Type) -> FreelyCall<T> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/sms/login",
                body: ["phone": phone, "sms_code": smsCode]
            )
            return try parseAuth(type, response: response)
        }
    }

    public static func loginWithAuthData(
        snsType: String,
        accessToken: String,
        expiresIn: String,
        userId: String,
        data: [String: Any]? = nil
    ) -> FreelyCall<FreelyUser> {
        loginWithAuthData(snsType: snsType, accessToken: accessToken, expiresIn: expiresIn, userId: userId, data: data, as: FreelyUser.self)
    }

    public static func loginWithAuthData<T: FreelyUser>(
        snsType: String,
        accessToken: String,
        expiresIn: String,
        userId: String,
        data: [String: Any]? = nil,
        as type: T.Type
    ) -> FreelyCall<T> {
        freelyCall {
            var body: [String: Any] = [
                "sns_type": snsType,
                "access_token": accessToken,
                "expires_in": expiresIn,
                "user_id": userId
            ]
            if let data, !data.isEmpty { body["data"] = data }
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/third-party/login",
                body: body
            )
            return try parseAuth(type, response: response)
        }
    }

    public static func loginWithAuthData<T: FreelyUser>(
        snsType: String,
        accessToken: String,
        expiresIn: String,
        userId: String,
        as type: T.Type,
        configure: (T) -> Void
    ) -> FreelyCall<T> {
        let draft = type.init()
        configure(draft)
        return loginWithAuthData(
            snsType: snsType,
            accessToken: accessToken,
            expiresIn: expiresIn,
            userId: userId,
            data: draft.customFields(),
            as: type
        )
    }

    public static func associateWithAuthData(
        snsType: String,
        accessToken: String,
        expiresIn: String,
        userId: String
    ) -> FreelyCall<Void> {
        freelyCall {
            _ = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/auth/third-party/associate",
                body: [
                    "sns_type": snsType,
                    "access_token": accessToken,
                    "expires_in": expiresIn,
                    "user_id": userId
                ]
            )
        }
    }

    public static func dissociateAuthData(_ snsType: String) -> FreelyCall<Void> {
        freelyCall {
            _ = try await HttpClient.delete("/public/apps/\(Freelybase.shared.appKey)/auth/third-party/\(snsType)")
        }
    }

    public static func currentUser() -> CurrentUserRequest<FreelyUser> {
        currentUser(as: FreelyUser.self)
    }

    public static func currentUser<T: FreelyUser>(as type: T.Type) -> CurrentUserRequest<T> {
        CurrentUserRequest(type: type)
    }

    public static func deleteCurrentUser() -> FreelyCall<Void> {
        freelyCall {
            _ = try await HttpClient.delete("/public/apps/\(Freelybase.shared.appKey)/auth/me")
            logout()
        }
    }

    public static func logout() {
        Freelybase.shared.clearToken()
    }

    public static func restoreCurrentUser() -> FreelyUser? {
        restoreCurrentUser(as: FreelyUser.self)
    }

    public static func restoreCurrentUser<T: FreelyUser>(as type: T.Type, maxCacheAge ms: Int = Int.max) -> T? {
        guard Freelybase.shared.isLoggedIn() else { return nil }
        guard let json = Freelybase.shared.loadUserJSON(),
              let savedAt = Freelybase.shared.loadUserCacheTime() else {
            return nil
        }
        if Date().timeIntervalSince1970 * 1000 - savedAt > Double(ms) { return nil }
        guard let data = json.data(using: .utf8),
              let map = FBJSON.object(from: data) as? [String: Any] else {
            return nil
        }
        let user = type.init()
        if map["data"] is [String: Any] {
            user.fillFromResponse(map)
            let payload = map["data"] as? [String: Any] ?? [:]
            let name = FBValue.string(payload["username"])
            let mail = FBValue.string(payload["email"])
            let phone = FBValue.string(payload["mobile"])
            if !name.isEmpty { user.username = name }
            if !mail.isEmpty { user.email = mail }
            if !phone.isEmpty { user.mobile = phone }
        } else {
            user.objectId = FBValue.string(map["object_id"])
            user.username = FBValue.string(map["username"])
            user.email = FBValue.string(map["email"])
            user.mobile = FBValue.string(map["mobile"])
        }
        return user
    }

    static func fetchCurrentUser<T: FreelyUser>(_ type: T.Type) async throws -> T {
        let response = try await HttpClient.get("/public/apps/\(Freelybase.shared.appKey)/auth/me")
        let user = type.init()
        if response["data"] is [String: Any] {
            user.fillFromResponse(response)
        }
        user.objectId = FBValue.string(response["object_id"])
        if response["created_at"] != nil { user.createdAt = FBValue.string(response["created_at"]) }
        if response["updated_at"] != nil { user.updatedAt = FBValue.string(response["updated_at"]) }
        user.username = FBValue.string(response["username"])
        user.email = FBValue.string(response["email"])
        user.mobile = FBValue.string(response["mobile"])
        if !(response["data"] is [String: Any]), type != FreelyUser.self, !user.objectId.isEmpty {
            if let dataResponse = try? await HttpClient.get("/public/apps/\(Freelybase.shared.appKey)/classes/_User/\(user.objectId)") {
                user.fillFromResponse(dataResponse)
            }
        }
        user.persistSession()
        return user
    }

    private static func parseAuth<T: FreelyUser>(_ type: T.Type, response: [String: Any]) throws -> T {
        let token = FBValue.string(response["access_token"])
        if token.isEmpty {
            throw FreelyException("认证响应缺少 access_token")
        }
        Freelybase.shared.setToken(token)
        let userMap = response["user"] as? [String: Any] ?? [:]
        let user = type.init()
        user.objectId = FBValue.string(userMap["object_id"])
        user.username = FBValue.string(userMap["username"])
        user.email = FBValue.string(userMap["email"])
        user.mobile = FBValue.string(userMap["mobile"])
        user.persistSession()
        return user
    }
}

public final class CurrentUserRequest<T: FreelyUser> {
    private let type: T.Type
    private var policy: CachePolicy = .networkOnly
    private var maxAge = FreelyUser.defaultCacheAgeMs
    private var call: FreelyCall<T>?

    init(type: T.Type) {
        self.type = type
    }

    @discardableResult
    public func cachePolicy(_ policy: CachePolicy) -> CurrentUserRequest<T> {
        self.policy = policy
        return self
    }

    @discardableResult
    public func maxCacheAge(_ ms: Int) -> CurrentUserRequest<T> {
        maxAge = ms
        return self
    }

    @discardableResult
    public func onSuccess(_ handler: @escaping (T) -> Void) -> CurrentUserRequest<T> {
        ensure().onSuccess(handler)
        return self
    }

    @discardableResult
    public func onFailure(_ handler: @escaping (FreelyException) -> Void) -> CurrentUserRequest<T> {
        ensure().onFailure(handler)
        return self
    }

    public func cancel() {
        call?.cancel()
    }

    public func awaitResult() async -> FreelyResult<T> {
        await ensure().awaitResult()
    }

    private func ensure() -> FreelyCall<T> {
        if let call { return call }
        let type = self.type
        let policy = self.policy
        let maxAge = self.maxAge
        let created = freelyCall { try await Self.load(type, policy: policy, maxAge: maxAge) }
        call = created
        return created
    }

    private static func load(_ type: T.Type, policy: CachePolicy, maxAge: Int) async throws -> T {
        switch policy {
        case .cacheOnly:
            guard let cached = FreelyUser.restoreCurrentUser(as: type, maxCacheAge: maxAge) else {
                throw FreelyException("缓存未命中", statusCode: FreelyException.CACHE_MISS)
            }
            return cached
        case .cacheElseNetwork:
            if let cached = FreelyUser.restoreCurrentUser(as: type, maxCacheAge: maxAge) {
                return cached
            }
            return try await FreelyUser.fetchCurrentUser(type)
        case .networkElseCache:
            do {
                return try await FreelyUser.fetchCurrentUser(type)
            } catch {
                if let cached = FreelyUser.restoreCurrentUser(as: type, maxCacheAge: Int.max) {
                    return cached
                }
                throw error
            }
        case .networkOnly:
            return try await FreelyUser.fetchCurrentUser(type)
        }
    }
}

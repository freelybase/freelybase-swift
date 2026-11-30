# Freelybase Swift SDK

苹果平台（iOS、macOS、tvOS、watchOS、visionOS）SDK，能力与 Kotlin SDK 对齐。

## 安装

在 Xcode 里选择 **File > Add Package Dependencies**，用本地路径添加本目录 `sdk/swift`。产品名为 `Freelybase`。

```swift
.package(path: "../sdk/swift")
```

`sdk/ios/freelybase` 工程会引用同一份包，并 `@_exported import Freelybase`。

## 初始化

```swift
Freelybase.initialize(appKey: "your_app_key")
Freelybase.debug = true
```

默认地址是 `https://www.freelybase.com/api` 与 `wss://www.freelybase.com`。`enableEncryption` 默认为 `true`，算法为 RSA-OAEP SHA-256 + AES-256-GCM。可以 `await Freelybase.ensureEncryptionReady()` 等待公钥就绪。

## 模型

字段需要声明为 `@objc dynamic`，SDK 才能读写。

```swift
final class Post: FreelyObject {
    override class var defaultTableName: String { "Post" }
    @objc dynamic var title: String = ""
    @objc dynamic var author: AppUser?
    @objc dynamic var tags: [Tag] = []
}
```

一对一字段的类型是 `FreelyObject` 子类，保存时写成 `objectId`。一对多可以直接用数组；需要增量增删时用 `FreelyRelation`。

## 能力

- 数据：`save` / `fetch` / `update` / `delete`，以及 `saveAll` / `updateAll` / `deleteAll`
- 查询：比较、存在性、模糊、正则、集合、时间、地理位置、`or` / `and`、排序分页、`select` / `include`、`relatedTo`、子查询、缓存策略
- 用户：用户名、邮箱、短信注册登录，验证码，资料、改密、重置密码、第三方登录与绑定，当前用户缓存，注销与退出
- 文件：本地 URL、路径、`Data` 上传，以及批量上传
- 实时：`FreelyLiveQuery` 监听创建、更新、删除，并在客户端过滤
- 回调：`subscribeWebhook`、`listWebhookLogs`、`getWebhookLog`
- 请求：`onSuccess` / `onFailure` / `awaitResult()`，失败为 `FreelyException`

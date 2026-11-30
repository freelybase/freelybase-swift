import Foundation

public enum FreelyResult<T> {
    case success(T)
    case failure(FreelyException)

    public var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    public var isFailure: Bool {
        if case .failure = self { return true }
        return false
    }

    public func getOrNull() -> T? {
        if case .success(let value) = self { return value }
        return nil
    }

    public func getOrThrow() throws -> T {
        switch self {
        case .success(let value):
            return value
        case .failure(let error):
            throw error
        }
    }

    public func getOrDefault(_ defaultValue: T) -> T {
        if case .success(let value) = self { return value }
        return defaultValue
    }

    public func map<R>(_ transform: (T) throws -> R) -> FreelyResult<R> {
        switch self {
        case .success(let value):
            do {
                return .success(try transform(value))
            } catch let error as FreelyException {
                return .failure(error)
            } catch {
                return .failure(FreelyException(error.localizedDescription, detail: error.localizedDescription))
            }
        case .failure(let error):
            return .failure(error)
        }
    }
}

/// 异步请求句柄。创建后立即开始请求；回调切回主线程。
/// 成功和失败回调可以在请求结束后补绑，已完成的结果会立刻派发。
public final class FreelyCall<T> {
    private let work: Task<T, Error>
    private let lock = NSLock()
    private var successHandler: ((T) -> Void)?
    private var failureHandler: ((FreelyException) -> Void)?
    private var finallyHandler: (() -> Void)?
    private var stored: FreelyResult<T>?

    public init(_ block: @escaping () async throws -> T) {
        work = Task { try await block() }
        Task { [weak self] in
            await self?.finish()
        }
    }

    @discardableResult
    public func onSuccess(_ handler: @escaping (T) -> Void) -> FreelyCall<T> {
        lock.lock()
        successHandler = handler
        let existing = stored
        lock.unlock()
        if case .success(let value)? = existing {
            DispatchQueue.main.async { handler(value) }
        }
        return self
    }

    @discardableResult
    public func onFailure(_ handler: @escaping (FreelyException) -> Void) -> FreelyCall<T> {
        lock.lock()
        failureHandler = handler
        let existing = stored
        lock.unlock()
        if case .failure(let error)? = existing {
            DispatchQueue.main.async { handler(error) }
        }
        return self
    }

    @discardableResult
    public func onFinally(_ handler: @escaping () -> Void) -> FreelyCall<T> {
        lock.lock()
        finallyHandler = handler
        let done = stored != nil
        lock.unlock()
        if done {
            DispatchQueue.main.async { handler() }
        }
        return self
    }

    public func cancel() {
        work.cancel()
    }

    public func awaitResult() async -> FreelyResult<T> {
        await Self.wrap(work)
    }

    private func finish() async {
        let result = await Self.wrap(work)
        lock.lock()
        if stored != nil {
            lock.unlock()
            return
        }
        stored = result
        let success = successHandler
        let failure = failureHandler
        let finally = finallyHandler
        lock.unlock()
        await MainActor.run {
            switch result {
            case .success(let value):
                success?(value)
            case .failure(let error):
                failure?(error)
            }
            finally?()
        }
    }

    private static func wrap(_ work: Task<T, Error>) async -> FreelyResult<T> {
        do {
            return .success(try await work.value)
        } catch let error as FreelyException {
            return .failure(error)
        } catch is CancellationError {
            return .failure(FreelyException("请求已取消", statusCode: FreelyException.OPERATION_FAILED, detail: "请求已取消"))
        } catch {
            return .failure(FreelyException(error.localizedDescription, detail: error.localizedDescription))
        }
    }
}

public func freelyCall<T>(_ block: @escaping () async throws -> T) -> FreelyCall<T> {
    FreelyCall(block)
}

public func fbCall<T>(_ block: @escaping () async throws -> T) -> FreelyCall<T> {
    freelyCall(block)
}

public typealias FBResult<T> = FreelyResult<T>
public typealias FBCall<T> = FreelyCall<T>

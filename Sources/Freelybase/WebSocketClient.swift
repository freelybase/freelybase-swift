import Foundation

final class FBWebSocket: NSObject, URLSessionWebSocketDelegate {
    var onOpen: (() -> Void)?
    var onMessage: ((String) -> Void)?
    var onTerminal: ((Error?) -> Void)?

    private var session: URLSession!
    private var task: URLSessionWebSocketTask?
    private var ping: DispatchSourceTimer?
    private let lock = NSLock()
    private var finished = false
    private var closedByClient = false

    override init() {
        super.init()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: .default, delegate: self, delegateQueue: queue)
    }

    func connect(_ url: URL) {
        lock.lock()
        finished = false
        closedByClient = false
        lock.unlock()
        task?.cancel(with: .goingAway, reason: nil)
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let socket = session.webSocketTask(with: request)
        task = socket
        socket.resume()
        receive(socket)
    }

    func close() {
        lock.lock()
        closedByClient = true
        lock.unlock()
        stopPing()
        task?.cancel(with: .normalClosure, reason: Data("client unsubscribe".utf8))
        task = nil
        session.invalidateAndCancel()
    }

    private func receive(_ socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.finish(error)
            case .success(let message):
                let text: String?
                switch message {
                case .string(let value):
                    text = value
                case .data(let data):
                    text = String(data: data, encoding: .utf8)
                @unknown default:
                    text = nil
                }
                if let text {
                    self.onMessage?(text)
                }
                self.receive(socket)
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        startPing()
        onOpen?()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        finish(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error)
    }

    private func finish(_ error: Error?) {
        lock.lock()
        let clientClosed = closedByClient
        if finished {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        stopPing()
        if clientClosed { return }
        onTerminal?(error)
    }

    private func startPing() {
        stopPing()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 30, repeating: 30)
        timer.setEventHandler { [weak self] in
            self?.task?.sendPing { _ in }
        }
        timer.resume()
        ping = timer
    }

    private func stopPing() {
        ping?.setEventHandler {}
        ping?.cancel()
        ping = nil
    }
}

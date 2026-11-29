import Foundation
import Testing

@testable import PacebarCore

private actor FakeRunner {
    private var results: [Result<Data, FetchProblem>]
    private let delay: Duration
    private(set) var calls = 0

    init(_ results: [Result<Data, FetchProblem>], delay: Duration = .zero) {
        self.results = results
        self.delay = delay
    }

    func run() async -> Result<Data, FetchProblem> {
        calls += 1
        let result = results.count > 1 ? results.removeFirst() : results[0]
        try? await Task.sleep(for: delay)
        return result
    }
}

private let token = Data("{}".utf8)

@Suite struct KeychainReaderTests {
    @Test func concurrentReadsShareOneRun() async {
        let fake = FakeRunner([.success(token)], delay: .milliseconds(150))
        let reader = KeychainReader { await fake.run() }
        async let a = reader.read(.automatic)
        async let b = reader.read(.explicit)
        async let c = reader.read(.automatic)
        async let d = reader.read(.explicit)
        let results = await [a, b, c, d]
        #expect(await fake.calls == 1)
        #expect(results.allSatisfy { $0 == .success(token) })
        // Once it has finished, the next read starts a fresh run.
        _ = await reader.read(.automatic)
        #expect(await fake.calls == 2)
    }

    @Test func afterADenialOnlyAnExplicitRefreshReads() async {
        let fake = FakeRunner([.failure(.keychain(51)), .success(token)])
        let reader = KeychainReader { await fake.run() }
        #expect(await reader.read(.automatic) == .failure(.keychain(51)))
        #expect(await fake.calls == 1)

        // Poll loop, wake, retry, and popover-open reads all report the denial without asking again.
        for _ in 0..<5 {
            #expect(await reader.read(.automatic) == .failure(.keychain(51)))
        }
        #expect(await fake.calls == 1)

        #expect(await reader.read(.explicit) == .success(token))
        #expect(await fake.calls == 2)
    }

    @Test func automaticReadsResumeAfterASuccessfulRefresh() async {
        let fake = FakeRunner([.failure(.keychain(51)), .success(token)])
        let reader = KeychainReader { await fake.run() }
        _ = await reader.read(.automatic)
        _ = await reader.read(.explicit)
        #expect(await reader.read(.automatic) == .success(token))
        #expect(await fake.calls == 3)
    }

    @Test func aMissingItemIsNotADenial() async {
        let fake = FakeRunner([.failure(.signedOut), .success(token)])
        let reader = KeychainReader { await fake.run() }
        #expect(await reader.read(.automatic) == .failure(.signedOut))
        #expect(await reader.read(.automatic) == .success(token))
        #expect(await fake.calls == 2)
    }
}

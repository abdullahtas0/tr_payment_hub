/// Local provider emulator and backend contract checks, for tests of a
/// merchant backend without provider credentials (what `trph mock` and
/// `trph verify` run).
///
/// ```dart
/// final mock = MockProviderServer();
/// final url = await mock.start(port: 0);
/// // Configure IyzicoConfig / PayTRConfig with baseUrlOverride: '$url'
/// // and the MockCredentials, start your backend, then:
/// final results = await ContractVerifier(
///   target: backendUrl,
///   provider: ProviderType.paytr,
///   mock: mock,
///   orderId: 'ORDER-1',
///   amount: const Money.minor(15050, Currency.tryLira),
/// ).run();
/// ```
library;

export 'src/cli/mock/mock_server.dart'
    show
        MockCard,
        MockCredentials,
        MockPayment,
        MockPaymentState,
        MockProviderServer,
        MockScenario,
        MockTamper,
        mockCards;
export 'src/cli/verify/contract_verifier.dart'
    show ContractVerifier, VerifyResult, VerifyScenario;

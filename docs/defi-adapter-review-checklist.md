# DeFi adapter review checklist

This checklist helps maintainers review DeFi adapter changes consistently before merge.

## Adapter metadata

Each adapter should document protocol name, supported chains, contract address configuration, required environment variables, read-only behavior, transaction behavior, and known protocol limitations.

## Safety checks

- Do not commit private keys, mnemonics, wallet secrets, or private RPC URLs.
- Make RPC URLs configurable.
- Handle external call timeouts and failures.
- Validate token decimals and numeric precision.
- Fail clearly for unsupported chains.
- Keep tests independent from live funds.

## Test checklist

- Unit tests cover configuration validation.
- Mocked protocol responses cover success and failure paths.
- Token decimal handling is tested.
- Network failures do not crash the adapter.
- Documentation examples match implemented configuration.
- Reviewers can run tests without private credentials.

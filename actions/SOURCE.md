# Where Spoonjoy's actions come from

Spoonjoy declares each action once, in spoonjoy-v2. This app vendors that declaration and Ouro UI core's generator,
and compiles the Swift the generator makes from it. Don't edit anything here by hand; change the declaration in
spoonjoy-v2, then copy it here and run `node tools/ouro-actions/ouro-actions.mts generate actions/spoonjoy.actions.mts actions/generated`.

The Actions workflow (`.github/workflows/actions.yml`, `scripts/check-actions-drift.sh`) fails when any line below stops being true.

- declaration-repo: spoonjoy/spoonjoy-v2
- declaration-path: actions/spoonjoy.actions.mts
- declaration-commit: fded0c835ba1cdb417c365d0a3778c009a39971f
- declaration-sha256: 19e838cda218a83f55eae7aaadf632941523e75378b0de6d622c2768b41c55d9
- generator: ourostack/ouro-ui-core v1.17.17, tools/ouro-actions/ouro-actions.mts
- generator-sha256: 6f83f0ba73019dcfcf86c1b66818c8163babbf73c8821c571095c38a896be497
- claims-sha256: 31c13994ddcdd54abfaffb4bf203b12f873747dbdcd995f90cc73c40cedd401a

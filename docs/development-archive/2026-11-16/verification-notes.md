# Consolidation verification notes

Baseline portable verification passed all 74 checks. The initial dev pass exposed an existing race in the owned-exec test: Linux can report the new executable before argv is populated. A controlled run observed this transition in 32 of 40 children; all converged correctly. Production `identity` deliberately preserves this pending state.

The test-only repair waits for the expected executable and nonempty argv under the original five-second deadline, then keeps the exact argv assertion. Deterministic regressions cover pending-to-ready, bounded timeout, and rejection of wrong nonempty argv. Production identity and runtime code remain unchanged. Failed initial evidence is retained separately; it is not reported as a passing run.

Final consolidated portable verification is rerun after this repair. Live gameplay, native-engine contracts and full release qualification are separate and have not been newly established by consolidation.

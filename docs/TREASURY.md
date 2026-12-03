# Cycle manager

Open **Cycle manager** from the Lookout sidebar after signing in. Workspace readers can see the balances, rules and recent top-ups. Treasury operators can change rules and convert ICP. Lookout board publishers, product managers and workspace administrators receive no spending authority from those roles.

## Initial setup

The fixed recovery administrator registers the frontend canister and the operator's Lookout-specific Internet Identity principal. Use the principal shown in the operator's signed-in Cycle manager page. Keep the recovery identity separate from shared agent identities.

```sh
icp canister call "$BACKEND_ID" configureTreasury \
  "(principal \"$FRONTEND_ID\", principal \"$OPERATOR_PRINCIPAL\")" \
  --network ic --identity "$RECOVERY_IDENTITY"
```

Grant the backend read-only status access to the frontend. This requires ICP CLI 1.4 or later. Check existing status visibility first so you preserve any existing readers.

```sh
icp canister settings show "$FRONTEND_ID" --network ic --identity "$CONTROLLER_IDENTITY"
icp canister settings update "$FRONTEND_ID" --network ic \
  --identity "$CONTROLLER_IDENTITY" --add-status-viewer "$BACKEND_ID"
```

The recovery administrator can add or remove an existing workspace reader's treasury access without changing other operators or any top-up rules.

```sh
icp canister call "$BACKEND_ID" setTreasuryOperator \
  "(principal \"$OPERATOR_PRINCIPAL\", true)" \
  --network ic --identity "$RECOVERY_IDENTITY"
```

Use `false` to revoke access. This role can convert ICP and configure top-ups, including for an operator using a shared identity.

The backend can already read its own status. Verify both observations in Lookout before enabling a rule. Both targets start with automatic top-ups off.

## Funding and rules

- Send ICP or TCYCLES to the displayed principal's default ledger account. Use the native ICP ledger and the Internet Computer cycles ledger respectively.
- Convert ICP in Lookout to fund the TCYCLES reserve. The ICP ledger transfer and cycles ledger deposit charge fees. TCYCLES sent directly to the wallet are ready to use for top-ups.
- Save a threshold and a fixed refill amount per canister. The backend checks every 15 minutes and will request at most one successful refill per canister in a 24-hour period. It requires a balance observation and enough TCYCLES to cover the refill and withdrawal fee.
- Keep enough native cycles on the Lookout backend to run the timer. If the backend freezes, independently fund it through an external tool to restart monitoring.
- If a conversion is interrupted, **Check pending conversion** uses the same payment timestamp or ledger block. An uncertain top-up pauses automatic spending for that canister. Check ledger history and the receiving canister balance before recovering it.
- This version accepts only the Lookout frontend and backend. It has no general transfer screen for sending treasury funds to external wallets.

Never test these flows with production funds. Use an isolated local ICP network with synthetic funds to exercise conversion and canister top-ups.

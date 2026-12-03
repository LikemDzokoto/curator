# Errors a caller can meet

| Where | Errors |
|---|---|
| Constructor | `FloorBpsTooHigh`, `MinWidthBelowTickSpacing`, `WidthNotMultipleOfTickSpacing`, `MinWidthAboveMaxWidth`, `ZeroRebalancesPerEpoch`, `PerfFeeTooHigh`, `ZeroOracle`, `ZeroCurator`, `NonPositiveTickSpacing`, `ZeroEpochLength`, `ZeroOracleMaxAge`, `ZeroCuratorTimeout`, `ZeroReceiptWindow`, `ZeroInitializer` |
| Pool callbacks | `NotInitializer`, `PoolAlreadyBound`, `NativeCurrencyUnsupported`, `WrongTickSpacing`, `DynamicFeeUnsupported`, `OnlyVault`, `DonationsDisabled` |
| Vault | `PoolNotBound`, `AlreadyInitialized`, `NotInitialized`, `ZeroShares`, `ZeroDeposit`, `SlippageExceeded`, `BelowMinimum`, `TransferShortfall` |
| Intent | `BadSignature`, `BadNonce`, `Expired` |
| Bounds | `FloorIsUntouchable`, `BadSlot`, `BadMoveBps`, `EmptySource`, `TargetSlotOccupied`, `TickNotAligned`, `TickOutOfRange`, `WidthOutOfBounds`, `ShiftTooLarge`, `TooManyRebalances`, `TooSoon`, `TooManyOpenReceipts`, `MoveBudgetExceeded`, `NothingToMove`, `InsufficientIdle` |
| Price guard | `PriceOutOfBand`, `OracleStale`, `OracleInvalid` |
| Receipts and fallback | `UnknownReceipt`, `ReceiptNotReady`, `ReceiptAlreadySettled`, `CuratorNotSilent`, `NothingToRedeploy` |
| Internal safety | `UnknownAction`, `UnexpectedCredit`, `NegativePokeDelta` |

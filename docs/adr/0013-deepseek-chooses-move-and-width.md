# DeepSeek chooses move or hold and the width

The model gets recent price movement, volatility, past receipts and the limits, and returns JSON: MOVE or HOLD, range, one-line reason. Invalid or blank output is a HOLD. Model id comes from env, default deepseek-flash.

**Rejected:** Claude (operator chose DeepSeek); letting the model build transactions.
**Decided by:** Operator's choice; inversion for the HOLD default.

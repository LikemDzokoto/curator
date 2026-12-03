# Video script

`[n]` slide number · `→` press the right arrow · `↵` next slide

**[1]**
Hey, I'm Likem, and this is Mandate: a Uniswap v4 hook that puts limits on whoever manages your liquidity, and gives every move a receipt.

↵

**[2]**
A lot of LPs now let a curator rebalance their liquidity for them.

→ That curator can move your range anywhere.

→ They can rebalance right after someone pushed the price. In our test, that one move took 5.4 out of 2,000 from depositors.

→ And nobody checks whether a move did better than just leaving it alone.

→ So it's basically: just trust me.

↵

**[3]**
Mandate does three things.

→ Before a move, the hook checks it against fixed rules, and reverts if it breaks one.

→ After a move, a receipt shows whether it did better than doing nothing.

→ And depositors can always withdraw.

↵

**[4]**
What's different?

→ Mandate refuses a bad move before it happens, instead of punishing it afterwards.

→ The curator holds no key to the vault. They only sign an EIP-712 intent, and anyone can submit it.

→ The rules are fixed in the hook at deployment.

→ And every decision gets an on-chain receipt.

↵

**[5]**
→ Here's the hook. It only uses four callbacks. ↵

**[6]**
→ Before every swap, it records the price at the start of the block. The price guard checks against that and against Chainlink, so a pushed price gets refused. ↵

**[7]**
→ The rebalance checks the curator's signature and every limit before it moves anything. Anyone can send it, but only the curator can sign it. ↵

**[8]**
→ And the receipt is simply what the move earned, minus what doing nothing would have earned. ↵

**[9]**
Here's the app, on a local fork of Unichain Sepolia: real contracts, nothing broadcast.

▶ [play demo video]

[caption 2] I deposit some WETH.

[caption 4] As the curator, I shift the range too far, and it's refused.

[caption 5] A move inside the limits passes,

[caption 6] I sign it,

[caption 7] and anyone can execute it.

[caption 8] Sending the same intent again is refused.

[caption 10] Settling a receipt shows the move against doing nothing.

[caption 11] And I withdraw, with nothing in the way.

■ [back to slides] ↵

**[10]**
We also tried to break it. Price pushes, fake receipts and donations are all refused. The one thing it doesn't stop is lots of small moves inside the limits.

↵

**[11]**
On fourteen days of real swaps, the worst day with Mandate lost 12.73, against 25.17 without it. To be fair, a passive range still beat both.

↵

**[12]**
It's on testnet and not audited yet. But now every curator move is checked and priced, and you can always leave. That's Mandate. Thanks for watching!

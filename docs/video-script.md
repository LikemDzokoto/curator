# Video script

`[n]` slide number · `→` press the right arrow · `↵` next slide · `‖` pause, say nothing

**[1]**
Hey, I'm Likem, and this is Mandate: a Uniswap v4 hook that puts limits on whoever manages your liquidity, and gives every move a receipt.

↵

**[2]**
A lot of LPs now let a curator rebalance their liquidity for them. The problem is how much freedom that curator has.

→ They can move your range anywhere, any time.

→ They can rebalance right after someone pushed the price.

→ And nobody tells you whether a move earned more than just leaving the position alone.

→ So it's basically: just trust me.

↵

**[3]**
And one pushed price is enough. An attacker pushes the price, the rebalance runs at that bad price, and the attacker swaps back, all in the same block. We tested it with our guard switched off,

→ and one rebalance took 5.4 out of 2,000 from depositors, without them ever noticing.

↵

**[4]**
Mandate fixes this in three ways.

→ Before a move, the hook checks it against fixed rules, and reverts if it breaks one.

→ After a move, a receipt shows whether it did better than doing nothing.

→ And depositors can always withdraw.

→ ‖

↵

**[5]**
So what's different?

→ Usually a bad move gets penalised after the damage is done. Mandate refuses it before.

→ The curator holds no key to the vault. They only sign an EIP-712 intent, and anyone can submit it.

→ The rules are stored in the hook at deployment, and nobody can change them.

→ And every decision gets a receipt on chain, not a dashboard number.

↵

**[6]**
Here's what one rebalance looks like.

→ The curator signs an intent.

→ Anyone submits it.

→ The hook checks the signature, the nonce, every limit and the price.

→ If it all passes, the liquidity moves and a receipt opens.

→ An hour later, anyone can settle it.

→ If any check fails, the whole transaction reverts.

↵

**[7]**
These are the limits on our pool. Now let's see the code.

↵

**[8]**
→ This is the whole hook. It only uses four callbacks. ↵

**[9]**
→ Before every swap, the hook records the price at the start of the block, so a push later in that block can't change it. ↵

**[10]**
→ Donations are refused, since they could make a bad move look good, and only the vault can add liquidity. ↵

**[11]**
→ The rebalance verifies the curator's signature, checks every limit, and only then moves the liquidity. Anyone can call it, but only the curator can sign it. ↵

**[12]**
→ The price guard checks the current price against the start of the block, and the start of the block against Chainlink. A pushed price fails one of them. ↵

**[13]**
→ The receipt compares what the move earned with what the old position would have earned. Positive means the move helped. ↵

**[14]**
→ And withdraw has no curator, oracle or price check, so nothing can stop you leaving. ↵

**[15]**
Now the app. This runs on a local fork of Unichain Sepolia: the real contracts, but nothing is broadcast.

▶ [play demo video]

[caption 1] First I connect a wallet.

[caption 2] The guard is green, so I deposit some WETH.

[caption 3] These are the rules, read straight from the hook.

[caption 4] As the curator, I shift the range too far, and it's refused.

[caption 5] A move inside the limits passes every check.

[caption 6] I sign the intent,

[caption 7] anyone executes it, and a receipt opens.

[caption 8] Submitting it again is refused: the nonce is used.

[caption 9-10] Settling a receipt shows the move against doing nothing.

[caption 11] And I withdraw half, with nothing in the way.

[caption 12] Then fourteen days of real swaps.

■ [back to slides] ↵

**[16]**
We also tried to break it.

→ Price pushes are refused.

→ So is faking a good receipt.

→ Donations are refused.

→ A deposit sandwich makes no profit.

→ A silent curator can be switched to passive by anyone.

→ But it doesn't stop lots of small moves inside the limits.

↵

**[17]**
We also replayed fourteen days of real mainnet swaps.

→ On the worst day, the curator with Mandate lost 12.73, and without it, 25.17.

→ → → To be fair, a passive range still beat both.

↵

**[18]**
→ → → → It's not finished: small moves still cost a bit, curator pay is off, and it's testnet only.

↵

**[19]**
Curators can still move your liquidity, but now every move is checked and priced, and you can always leave. That's Mandate. Thanks for watching!

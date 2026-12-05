# ENSv2 Sepolia: names and keeper rights (ticket 67)

Checked 5 December 2026 on Ethereum Sepolia (11155111). No transaction has been sent.

## Result
- `curators.eth` is **available**: `ETHRegistrar.isAvailable("curators")` returned true (so did `mandatecurators`).
  This can change until the operator registers it. Price: 8.000021 MockUSDC for 365 days.
- Narrow write rights are **possible per record key**, proven on a Sepolia fork (`test/EnsV2.fork.t.sol`), not yet on testnet.

## Limits of that right (say these honestly)
- A text grant is scoped by key, **not by name**: it covers that key on every name the resolver serves
  ([ENS docs](https://docs.ens.domains/ensv2/permissioned-resolver)). Both curators share one resolver, which holds only our names.
- It limits **which** record, not the value. The keeper can write any string to `curator.score`, `curator.contract` and
  the two `agent-registration[..][id]` keys: it can clear a link, and could also rewrite or restore it. "Only clearing"
  is our keeper's behaviour, not something ENS enforces. Enforcing it would need a wrapper contract holding the role.
- The name owner (operator) keeps every right and can revoke the grants.

## Contracts
Addresses from the [ENS deployments page](https://docs.ens.domains/learn/deployments/), each with source verified on
[Sourcify](https://sourcify.dev) (deployment of 1 October 2026; `UserRegistryImpl` verified 11 November). The interfaces
in `script/EnsV2.s.sol` were written from those sources, because the public `contracts-v2` main branch is older.

| Contract | Address |
|---|---|
| ETHRegistrar | `0xf633e7FC17e2bbE0D0965D18ec1821dcB754a3d3` |
| ETHRegistry | `0xD4eBcbBdF463C9c45784603Db0dDD499BC44A8B4` |
| VerifiableFactory | `0xDa70306C98E97eCe36F997a21368e53298572991` |
| PermissionedResolver (implementation) | `0x115eb53F0c60696633855F90b138178Fb40b2b2C` |
| UserRegistry (implementation) | `0x0822d199699f0a9D378617817a1439663234a126` |
| UniversalResolver proxy | `0xeEeEEEeE14D718C2B47D9923Deab1335E144EeEe` |
| MockUSDC (payment, open mint) | `0x240b0316Df57887DBBE58b586508b19e633a14aa` |
| ERC-8004 IdentityRegistry ([source](https://github.com/erc-8004/erc-8004-contracts)) | `0x8004A818BFB912233c491871b3d84c89A494BD9e` |

## How it works
- Registration is commit, wait 60 s (commitment expires after 24 h), register. Each account deploys its own resolver proxy.
- Subnames need our own `UserRegistry` proxy set as the subregistry of `curators.eth`: `alpha.curators.eth` and
  `rule.curators.eth`, each with `addr` = its signer.
- Links ([ENSIP-25](https://docs.ens.domains/ensip/25)): text `agent-registration[<ERC-7930 registry>][<agentId>]` = `1`;
  the other direction is the ENS service in the [ERC-8004](https://eips.ethereum.org/EIPS/eip-8004) registration file.
- Keeper grants: `grantSetterRoles(setText(_, key, _), keeper)`. It gets no registry role and no other resolver role.
- The fork test shows these keeper calls revert: another text key, another agent id, `setAddress`, `setName`,
  `setContenthash`, `setData`, record linking, upgrade, granting rights, `multicall` of a forbidden write, and on both
  registries: set resolver, set subregistry, unregister, transfer, new subname.

## Operator steps (these broadcast; nobody else runs them)
Needs in `.env`: `PRIVATE_KEY` (name owner, with Sepolia ETH), `ENS_RPC_URL`, `ALPHA_SIGNER`, `RULE_SIGNER`, `KEEPER`
(addresses). Set `ENS_LABEL=mandatecurators` only if `curators` has been taken.

```sh
set -a; . ./.env; set +a
run() { forge script script/EnsV2.s.sol --rpc-url "$ENS_RPC_URL" --broadcast --slow "$@"; }
run --sig "commit()"      # deploys resolver and registry, mints MockUSDC, commits. Run once.
# wait at least 60 s
run --sig "register()"    # name, both subnames, signer addresses, keeper grants for score and contract
run --sig "identify()"    # two ERC-8004 entries
# read ALPHA_ID and RULE_ID from the mined Registered events (not the simulated output)
run --sig "link(uint256,uint256)" $ALPHA_ID $RULE_ID
# after the vaults are deployed (deployments/1301-agent.json, 1301-rule.json); PUBLIC_URL is the page's address
run --sig "publish()"
# deploys the curator registry and enrols both names; needs ALPHA_ID and RULE_ID in the environment
run --sig "enroll()"
```

Fork proof: `ENS_RPC_URL=<Sepolia RPC> forge test --match-path test/EnsV2.fork.t.sol`

## Still open
- `publish()` writes `curator.contract`, `curator.limits` and `curator.endpoint`; the keeper writes `curator.score` and
  needs `ALPHA_ID` and `RULE_ID`. `enroll()` records both in
  `CuratorRegistry`, which checks what each name says; it cannot read the vault on Unichain Sepolia.
- After the real run, repeat one refused keeper write against testnet with `cast call --from $KEEPER`.

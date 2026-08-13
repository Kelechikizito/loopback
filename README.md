# NOTICE

This repo is archived to be unarchived in the future.

## About

Loopback is a self-repaying loan product on Flare. Users deposit FXRP into a yield-generating vault (Firelight), borrow a stablecoin against it (Kinetic/Morpho), and instead of manually repaying, the yield their collateral earns is automatically harvested and applied to the debt until it's paid off — at which point they withdraw their FXRP, untouched. It closes the gap between "earn yield" and "pay down debt," which none of Flare's existing lending markets (Kinetic, Enosys, Morpho) currently automate.

## FDC Feedback for Loopback

Direct fit for the "no-bridge cross-chain value" story: FDC's EVMTransaction attestation type could verify the XRPL-side lock event that mints FXRP — reinforces your submission claim that FAssets minting is Flare's version of CCTP.
Not strictly needed for the core self-repay mechanic: harvesting yield and repaying debt happens entirely on Flare (Firelight/Kinetic/Morpho are all Flare-native), so SelfRepayVault itself doesn't need FDC to function.
Where it actually adds value: if you want provable proof-of-funding — e.g. a user shows they locked real XRP on XRPL before FXRP was minted — FDC gives you a verifiable, non-trusted way to reference that origin transaction onchain, which is a nice trust/transparency feature for your dashboard.
Cost/complexity tradeoff: submission → 90-180 second consensus round → DA Layer proof retrieval is a real latency and API-key dependency (rate-limited testnet verifier). Don't put this on your critical repayment path — use it only for an optional "verify origin" feature, not for every loop iteration.
Realistic scope for the hackathon: use FDC once, for a demo-able "proof of XRP origin" badge on the dashboard, not as core infrastructure. Rebuilding a full FDC integration on top of everything else you're already building (Firelight, Kinetic, SelfRepayVault) risks spreading your time too thin before Aug 14.
Bonus for judging: naming FDC explicitly in your submission — even for a small feature — adds another "meaningful Flare integration" point on top of FTSO and FAssets, without much extra build cost if scoped as above.

## FTSO Feedback for Loopback

- **This is your core piece of Flare infra, more than FDC**: pricing FXRP-collateral value and USDT0 debt needs a live rate, and FTSOv2 gives block-latency updates (~1.8s) for free onchain — no separate oracle integration to build.
- **Direct use in `SelfRepayVault`**: when harvesting yield and applying it to debt, convert yield value to debt-token terms using FTSO's feed — this is the actual "meaningful Flare integration" judges want to see, not decorative.
- **Also useful for collateral health**: if you add any liquidation/safety check (collateral value vs. debt), FTSO's feed is the natural price source — cheap, decentralized, already used by Kinetic and Enosys, so you're consistent with the rest of the ecosystem rather than inventing your own pricing.
- **No latency risk for your use case**: your repayment loop runs on a timer (not per-block), so you don't need to worry about FTSO's sub-2-second update cycle — a normal feed read at harvest time is enough, keep it simple.
- **Don't overbuild this part**: you don't need Scaling feeds or volatility incentives — those solve problems (large sudden price swings, anchor accuracy) that don't really apply to a periodic harvest-and-repay job. Block-latency feeds alone are sufficient and cheaper.
- **Concise submission line**: "Loopback uses FTSOv2 block-latency feeds to price harvested yield against outstanding debt at each repayment cycle" — short, accurate, and shows you understand what the oracle is for rather than just namedropping it.

## Integrations

### Can I integrate FDC attestation into Loopback?

- Yes, as an optional trust feature — not core. Use `EVMTransaction`/XRPL attestation to prove the original XRP lock behind a user's FXRP before it entered your vault, and show that proof on the dashboard.
- Don't wire it into the harvest/repay loop itself — that logic is Flare-native (Firelight → Kinetic/Morpho), so FDC adds latency (90-180s consensus) with no functional benefit there.
- Best framing for judges: "verify collateral origin," a one-time check per deposit, not a repeating dependency.

### Can I integrate a "yieldcoin" into Loopback?

Looking at the ecosystem chart, a few concrete options:

- **Use USDX as the debt token** instead of a generic stablecoin — it's Flare's own native stablecoin, so borrowing/repaying in USDX ties Loopback directly into Flare's own asset instead of an imported one (stronger "native Flare integration" story).
- **Mint your own yield-receipt token** — when a user deposits FXRP into Firelight through Loopback, issue them a tradable ERC-20 representing their share of accrued yield-toward-debt. This is a real differentiator: it makes an otherwise locked position liquid/composable.
- **Route the receipt token into Clearpool** for treasury-bond-style extra yield, or list it on **SparkDex/BlazeSwap** for secondary liquidity — gives your "yieldcoin" actual utility beyond just being a receipt.
- **Consider Sceptre's liquid staking (sFLR)** as a second collateral/yield source alongside FXRP — diversifies where the auto-repay yield comes from, which is a nice v2 feature to mention in your roadmap even if you don't build it for the deadline.

**Scope check**: pick one — either the USDX-as-debt-token swap (cheap, just changes which token you integrate) or the yield-receipt token (more build time, bigger differentiator). Don't try both before Aug 14.

## Good to know — that changes the cost/benefit math. Here's the most defensible way to build it without derailing the rest of the project.

## Best-fit FCC feature for Loopback: TEE-verified harvest keeper

- Instead of a plain cron script calling `harvestAndRepay()`, wrap that trigger logic in a **Flare Compute Extension (FCE)** running on a TEE machine.
- The TEE verifiably executes the "check yield, trigger repayment" logic, signs the result with its TEE identity, and that signature is what actually calls your contract — not a trusted-by-you script.
- This is the cleanest fit because it maps to a real FCC capability (secure offchain computation with integrity guarantees) instead of forcing privacy/cross-chain features you don't need.

## Concrete steps

1. **Start with the FCC getting-started guide** and an example extension — don't build the Docker/TEE setup from scratch, adapt an existing template.
2. **Define your FCE's job narrowly**: read collateral/debt state → compute yield to harvest → emit a signed instruction to call `harvestAndRepay()` on `SelfRepayVault`.
3. **Registration**: your TEE machine needs to register onchain with an attestation proof (code version hash of your Docker image) before it can be trusted.
4. **Wire the instruction relay**: Flare's data providers/cosigners pick up your instruction event, sign it, relay to the TEE, which executes and signs the result back to your contract.
5. **Fallback plan**: keep your basic keeper script as backup in case FCC access is unstable during the hackathon window — swap to TEE-triggered calls once confirmed working, don't block your core demo on it.

## Scope guardrail

- This is additive, not foundational — `SelfRepayVault`, Firelight, Kinetic/Morpho integration should all work standalone first. FCC upgrades _how_ the trigger is verified, it doesn't change _what_ the loan product does.
- Budget this as a stretch feature you attempt after the core loop works end-to-end on Coston2 — if FCC setup eats too much time, you still have a complete, judgeable product without it.

Loopback is a self-repaying loan product you're building for the Flare Summer Signal hackathon (Bounty 1).

**In plain terms:**

You have XRP. Right now, if you want cash without selling it, you'd take a loan against it and then have to remember to pay that loan back yourself, from your own pocket, on your own schedule.

Loopback removes that second part.

1. You deposit FXRP (XRP represented on Flare) into a vault called Firelight — it earns yield just sitting there.
2. Using that deposit as collateral, you borrow a stablecoin (USDT0) — this is your usable cash.
3. Here's the actual innovation: instead of you manually paying that loan back, the yield your FXRP is quietly earning gets automatically harvested and applied to your debt, on a repeating schedule, until it hits zero.
4. Once the debt is fully paid off — by the yield, not by you — you withdraw your original FXRP back, untouched.

So the pitch in one line: **deposit XRP-backed collateral, get a loan, and the loan pays itself off using yield your collateral was already earning — you never have to think about repayment.**

Nothing about that has changed since we started — the "former processes" (Firelight for yield, Kinetic/Morpho for the borrow, FTSO for pricing, the one-click contract call, the optional TEE-verified keeper) are all still the plan; they're just the _implementation details_ of this one core idea, not separate projects.

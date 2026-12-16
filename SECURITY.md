# Security policy

## Reporting a problem

Please report security problems privately, never in an issue or a pull request:

**[Report a vulnerability](https://github.com/ba-tools/deskling/security/advisories/new)** (the Security
tab, then "Report a vulnerability"). Only the maintainers can read it.

Say which version you use, your macOS version, what an attacker could do, and the steps to see it.

What happens next:

- a first reply within 3 working days, and news at least once a week after that;
- critical and high problems fixed in the next release;
- a security advisory published with the fix, at most 90 days after the report. We credit you if you
  would like that.

There is no bug bounty.

## Supported versions

Only the latest version gets fixes.

## What is covered

The app, its downloads and its updates, its connection to an OpenClaw gateway, and the voice
services in `Services/`.

These are not:

- OpenClaw itself, and what your assistant does there;
- macOS itself, and builds made by someone else.

We won't take action against anyone who looks for problems in good faith, on their own Mac, and
gives us time to fix what they find.

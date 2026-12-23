# parallel-captures

Twelve `baseline capture` processes run at the same time, one for each target, the way a build script captures each suite's target the moment it passes. Every one exits 0, `baseline show` lists all twelve and `targets` names none of them. Two faults used to hide here, which a single process never shows. Every writer once named its temporary file after the destination alone, so the writers shared one; the first rename moved it away and the next died with ENOENT, failing a build whose tests had passed. Each capture also read the baseline, added its own target and wrote the whole file back, so a capture that read before another wrote erased that other's target, and the target ran again next time for no reason.

Run it alone with `scripts/smoke-tests.sh parallel-captures`.

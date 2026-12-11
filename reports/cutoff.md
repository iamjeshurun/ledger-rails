# M4: period close under concurrent writes (seed 42, 10 runs per strategy)

Each run replays CutoffScenario(seed + i): 40 postings to one period over ~2 s, 6 of them held open
200-800 ms, and one close at 1 s. Both strategies replay the same plans. 400 postings per strategy.

| strategy | runs | close seconds (median / max) | worst writer stall s (median / max) | ops in v1 | adjustments | unexplained | v1 bytes unchanged |
|---|---:|---|---|---:|---:|---:|---|
| snapshot | 10 | 0.089 / 1.455 | 0.068 / 2.052 | 165 | 235 | 0 | true |
| lock | 10 | 0.533 / 0.813 | 0.478 / 0.838 | 196 | 204 | 0 | true |

Host 1-minute load (container view of /proc/loadavg): 1.63 at start, 1.69 at end.
Timings are from one Docker host and are illustrative, not production figures.

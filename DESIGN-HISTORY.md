# BetterBrainer: design history

Dated records moved out of `DESIGN.md` on 2026-11-21: release records, test rounds, review and refactor logs, and
decisions and statuses that later work replaced, in their original order and wording. `DESIGN.md` describes the mod as it
is now; this file is the evidence for how it got there and is not kept current. It is not release notes: GitHub releases
are those.

Status 2026-11-09: 1.2.0 released (1.1.0 plus the Search and Drill input fixes, the both-enabled warning and shared core helpers; Decisions, 2026-11-08), together with NoBrainer 4.3.0 with the same shared code. ModID `BetterBrainer`. Verified: static and offline (see Tests); the Drill and Balance code passed in game in NoBrainer; the Frequency pipeline is not yet confirmed in game.

Relation to NoBrainer (`mods/active/NoBrainer/DESIGN.md`): NoBrainer = this mod + servo skull + Symbols reroll + Search transition skip. The workspace sync tool keeps the shared code the same (`tools/mod-sync.json`, `docs/validation.md`, Sync groups): change it here, run `python -I tools\sync-mods.py propagate --mod BetterBrainer`, test and commit both mods, then `record` the group. Identical files are copied; `symbols.lua`, `search.lua`, the core and the data files are merged into NoBrainer's versions, which carry its additions. A release fails while the shared code differs (user requirement 2026-11-08). Never add reroll or transition skip back to BetterBrainer (user decision 2026-10-25: too strong).

## Decisions

- 2026-10-14 (user: "make it happen", after a read-only speed analysis the same day): build the three largest speed-ups: Search transition skip and Symbols reroll by reopening the terminal, and the Frequency pipeline. Rejected then: seed-predicted Drill and Search openings (they rely on a client reproducing each minigame extension's seed), and the final press and cancel in the same frame (a dropped press frame ends the session unsolved).
- 2026-10-25 (user: "jag vill återgå i betterbrainer till 1.0.4 ... de är för starka"): remove Symbols reroll, Search transition skip and their reopen controller from BetterBrainer; they live on in NoBrainer (its `DESIGN.md` has their design and in-game history). BetterBrainer keeps the Frequency pipeline (user decision the same day). `symbols.lua`, `search.lua`, `BetterBrainer_data.lua` and `BetterBrainer_localization.lua` are the 1.0.4 files; the core is 1.0.4 plus the pipeline's session-frame report, consumed-input flag and neutral first frame. The pipeline acts at speed 5 and needs no setting; it switches itself off for the mission after a mismatch, so failures cost time, never a wrong press.

## Balance centre hold (`balance.lua`)

- In game as NoBrainer, client of a mission server, 2026-10-28: the point stayed within 0.01-0.02 radii of the centre between kicks at normal ping, and within 0.03-0.04 at 311 ms. Kick peaks were 0.11-0.14 and 0.28-0.41; it never reached the edge.
- In game as BetterBrainer 1.1.0 (the only minigame mod loaded and enabled), client of a mission server, 2026-11-08, recorded with an Auspex streamed trace of `minigame_balance:start/stop/set_position/on_axis_set` (`balance-trace-1108`, beside the mission record `mission-balance-1108`): one Balance session of 10.07 s; 519 server positions received, 0.025 radii from the centre on average, 0.12 at most (single peaks of 0.08-0.12, presumably kicks), never at the edge (1.0); 525 axis inputs, 519 of them non-zero. No hitches during the session (about 136 fps, longest frame 10 ms), no log lines from the mod, Auspex 0.016-0.026 ms a frame. The player answered with the OK key 0.67 s after the stop. Not shown by this trace: whether the session ended in success (the objective's progression and the interaction result were not recorded).

## Tests

- 2026-11-08: speed 85/85 (12 new lifecycle cases: disable, gameplay exit, unload and auto-solve off mid-session leave no automation and no mistake), search 25/25 (4 new, fail without the fix), drill 36/36, reopen 14/14 (1 new, fails without the fix), balance 7/7, scan markers 4/4. The core-helper cuts gave byte-identical output.
- 2026-10-14, `tests/reopen_spec.lua`: Frequency pipeline mean solve 0.280 -> 0.136 s at 30 ms, 1.120 -> 0.472 s at 165 ms, 0.040 s on a local server; zero mistakes.
- 2026-10-25, after removing reroll and transition skip: `tests/reopen_spec.lua` 6/6 (Frequency cases only, same results), speed 73/73, search 21/21, drill 36/36, scan markers 4/4.
- 2026-10-28, Drill seed-predicted opening: `tests/reopen_spec.lua` 13/13 (the six Frequency cases plus NoBrainer's seven Drill cases, ported with its harness changes); kept board 3.045 s against 3.143 s without the opening at 30 ms receipts, 3.224 s against 3.458 s at 165 ms. Speed 73/73, search 21/21, drill 36/36, balance 7/7, scan markers 4/4.
- 2026-10-28, Drill fast-exit fix: `tests/reopen_spec.lua` 7/7 (6/7 without the fix: the Drill re-hack after a decoder interrupt closed unsolved on every seed it reached), speed 73/73, search 21/21, drill 36/36, scan markers 4/4.

## Runtime status

- 2026-11-08 input fixes and both-enabled warning: in game 2026-11-09 (`cm_habs`, client, Drill speed 1): two Drill hacks entered with W held kept planned aim on (every move predicted, no `unexplained`); all 48 hook targets hooked. Not yet seen in game: a decoder re-hack, Search, the warning (`TESTING.md`, 2026-11-08).
- 1.0.4: user-tested in remote missions at speed 5 (`TESTING.md`).
- Frequency pipeline (1.0.5): offline only; the remaining steps are in `TESTING.md` under the 2026-10-14 entry.
- Drill fast-exit fix and seed-predicted opening (2026-10-28, unreleased): both passed in game in NoBrainer the same day (identical `drill.lua`, NoBrainer `DESIGN.md`); BetterBrainer's own build is not yet tested in game (`TESTING.md`, 2026-10-28).

## Open items

- 2026-10-14: verify the Frequency pipeline in game as a dedicated-server client at speed 5 (`TESTING.md`, step 3).

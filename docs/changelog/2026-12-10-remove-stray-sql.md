# 2026-12-10: seven stray SQL files removed

`break_B1` to `break_B5` and `fn_board.sql`, `fn_dropins.sql` sat at the top of
the repo since a merge on 2026-12-01: the red-run copies and two function
drafts of a probe exercise, used by nothing (`git grep` found no reference).
John: "delete". `.gitignore` now ignores `/*.sql`, so scratch SQL at the top
level cannot be committed again by accident; real SQL lives under
`supabase/` and `tests/`.

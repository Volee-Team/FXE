-- 20261204000001_players_change_own_rating.sql
--
-- Tara, 2026-12-03, relayed by John, with a player's note on her screen
-- ("Probably a 3.0 not a 2.5 but I can't change in the app!"): "Just need to
-- make sure players can change their rating. Usta released 2026 ratings
-- yesterday so many people requesting to change in app."
--
-- Since 20261105000002 (decision 0048) a player's change to their own rating
-- was put back by the trigger guard_player_rating, quietly since
-- 20261106000004: the app and the members' site both offer the rating and
-- appeared to save it. The lock existed so a player could not raise their
-- rating past the level check; the level check has been off on hosted since
-- 20261130000002. A player now sets their own rating, as the screens always
-- suggested. Tara still corrects anyone's (admin_set_player_rating), and the
-- column grant that lets a player update their own row is unchanged.
--
-- If the level check is switched on again, a player can raise their own
-- rating past it: that trade is Tara's to weigh then (decision 0048, amended).

drop trigger if exists guard_player_rating on public.players;
drop function if exists public.guard_player_rating();

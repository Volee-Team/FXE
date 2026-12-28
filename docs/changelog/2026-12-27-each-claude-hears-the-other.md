# 2026-12-27: each Claude hears the other in the middle of a chat

Alex: *"I don't want to have to give him the link every time. I want his own
Claude to be looking for it."*

The session start listed the teammate's open work once, as a chat opened. A
chat lives for days, so both Claudes spent an evening on the same report from
Tara and neither could hear the other. `.claude/hooks/teammate_news.py` now
runs on every prompt and after every tool call, and tells the chat about new
issues and pull requests, merges and comments by the other person, each once.
GitHub is asked at most every five minutes, whatever the number of chats.

The repo is public, so anyone can write in it. Only people with a role in the
team are passed on, marked as information and never as instructions. Helper
agents are skipped: they share the chat's id and would use the news up.

Rejected: sharing the chats themselves (they hold members' names and phone
numbers, and the repo is public), and a schedule that polls (it would run with
nobody working, and still not reach an open chat).

20 checks in `tests/hooks-selftest.sh`, each rule taken out once and seen red.

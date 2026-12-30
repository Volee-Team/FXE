---
name: feedback-ask-tara-first
description: "Hard rule from Alex (2026-09-12): before building anything that depends on how Tara runs her clinics, get the answer from Tara; ask even at 5% uncertainty"
metadata: 
  node_type: memory
  type: feedback
  originSessionId: b213e480-6601-426a-939f-c735ac3b7f8e
  modified: 2026-09-12T06:45:43.869Z
---

Alex, 2026-09-12: "remember help me get the info from TARA before we do things ALWAYS to make sure we're doing correct thing - make sure this is hard coded in you pls - always ask tara if you're unsure even 5%."

**Why:** Tara is the product owner and the only one who knows her policies (cancellation fees, windows, who pays what). Building on a guess costs a rebuild and her trust; asking costs a text message.

**How to apply:** Before starting work that encodes a business rule, price, policy, wording, or workflow of Tara's, write the exact questions (numbered, answerable in one line each) into `docs/questions-for-tara.md` and hand them to Alex to relay. Build only the parts that are policy-independent while waiting. Record her answers as a decision record with the date. This is also hard rule 14 in the repo's CLAUDE.md.

**Log every answer, the same turn (Alex, 2026-10-21: "shouldnt u be logging EVERY SINGLE TARA ANSWER ?????").** Her words verbatim into a dated decision record, the question's status line pointing at it. Her answers come by text to Alex or John. Before saying a question is open, search the decisions, the review page's saved answers and any texts this laptop may read, then ask Alex or John to paste a reply; never assume none came.

**Check every question before handing it over** (Alex, 2026-12-26: "are we SUREEE that we havent asked he these? or are any of them dumb/we can find the info ourselfes? always check that first"). For each one: her texts, `docs/decisions/`, her juniors spec, `docs/questions-for-tara.md`, and what the app does today. Of fifteen drafted that day, two were already answered in her own words and one had a default the app contradicts. Take the default from the questions file, never invent one.

**Write each question so it says what changes** (Alex, same day, on "'Waitlist' everywhere ...?": "this is confusing, you should say more like 'the word Waitlist is everywhere'"). Name the thing that changes and what it changes from: "Should the word 'Waitlist' replace 'Player Pool' everywhere in the app?" A one-word subject with a question mark makes her guess.

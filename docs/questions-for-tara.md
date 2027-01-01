# FXE Tennis v1: Questions for Tara

These are the things the Developer Guide does not answer that change how the app gets built. Each one has a **default** listed. If a default is fine, just say "default" and we will build it that way. Anything you have an opinion on, overrule us.

Anything not on this list, we are deciding ourselves and you do not need to think about it.

---

## A. Registration windows and timing

**1. Are Thursday 8:00 AM and Friday 8:00 AM fixed for every clinic, or set per clinic?**
Why it matters: if it is always the same, we compute it automatically from the clinic date and you never touch it. If it varies, you get two time fields on every clinic form.
*Default: fixed rule, computed automatically, with an override field for special events.*
*ANSWERED: default built (decision 0001; override fields on the clinic form).*

**2. Thursday 8:00 AM of which week?**
For a Saturday clinic, is registration the Thursday two days before? What about a Monday clinic: the previous Thursday, or the Thursday four days earlier?
*Default: the most recent Thursday before the clinic date.*
*ANSWERED 2026-08-02 (decision 0001), confirmed 2026-08-27 (0007 §2): per service week, Thursday 08:00 members and Friday 08:00 everyone, derived from the week's Sunday. The default above was wrong on Fridays and Saturdays.*
*Superseded in part 2026-11-01 (decision 0046): everyone else opens Friday at 12:00 noon; members stay Thursday 08:00.*

**3. What does "registration close" actually stop?**
Does it stop new Player Pool entries too, or only new You're In! registrations? Can someone join the Player Pool an hour before the clinic starts?
*Default: registration close stops everything, and if you leave it blank the Pool stays open until the clinic starts.*
*ANSWERED 2026-08-27 (0007 §5): registration closes 3 hours before start for everyone, You're In! and Pool alike; inside that a player can send Tara a late request. Nothing is ever left blank.*

**4. Confirming the time zone is Eastern (Charlotte).**
*Default: yes, all times are Charlotte local, and the app handles daylight saving automatically.*
*Default built. Not explicitly confirmed; low risk.*
*ANSWERED 2026-10-04 (decision 0038): "The times should not convert to where the phone is ... Charlotte time". Every time in the app is Charlotte time wherever the phone is (`ClubTime.apply()`).*

---

## B. Capacity and invitations

**5. When you invite someone from the Player Pool, should the app stop you if the clinic is already at capacity?**
In other words, is internal capacity a hard limit or a guideline you can go over when you decide to?
*Default: it is a guideline. We show you the count, we never block you.*
*ANSWERED 2026-08-02 (decision 4): guideline, never blocks.*

**6. Can you put a player straight into You're In! without them registering in the app?**
Real situation: someone calls you or grabs you at the club and you just want to add them. The guide does not mention this and we think you will want it in week one.
*Default: yes, you can add any player to any clinic directly, and you can move anyone between statuses by hand.*
*ANSWERED 2026-08-02 (decision 3): yes, built as place_player.*

**7. When a You're In! player cancels, does that spot open back up automatically for the next member who registers?**
*Default: yes, the spot is live, so a member registering in the priority window can take it.*
*Default built. Not explicitly confirmed.*

---

## C. Members and ratings

**8. Member status is self-reported. A non-member can tick "yes" and get Thursday priority. Is that acceptable?**
We can leave it as your correction (you fix it in the player directory when you notice), or we can make member status something only you can set.
*Default: players self-report, and you can override it on their profile at any time.*
*ANSWERED 2026-08-02 (decision 5): self-reported at sign-up, Tara overrides. Since 2026-09-02 a player cannot change it after sign-up.*
*Update 2026-09-21: the iOS UI stopped offering the switch on 2026-09-02 ("Set by Tara"), but the column grant survived until `revoke update (is_member)` landed in 20260921000001; `admin_set_membership` is now the only write path.*

**9. What is the adult rating scale, exactly?**
NTRP 2.5 / 3.0 / 3.5 / 4.0 / 4.5+? Something FXE-specific? We need the exact list of options.
*ANSWERED 2026-08-02 (decisions 6+7): NTRP 2.0–5.0 in half steps, same chart as Volee, "5.0+" display only.*

**10. What should the "Need Help?" rating guide say?**
Please write the actual text you want players to read, one or two lines per rating level. This is player-facing copy so it should be in your voice, not ours.
*ANSWERED 2026-08-27 (0007 §3): Volee's guide stays.*

---

## D. Clinics

**11. What are the clinic categories?**
The create-clinic form has both "audience" and "category". Audience we understand as Ladies, Men, Coed, Juniors. What goes in category? (Drill, Cardio, Match Play, Clinic, Camp, Private Group, something else?) Give us the full list.
*ANSWERED 2026-08-02 (decision 8): no list, no filter; category stays free text. Audience is Ladies / Men / Coed in v1 (decision 9).*

**12. Do junior clinics need to be split by age or level?**
Right now all juniors are one bucket. If a parent of a 9 year old and a parent of a 16 year old both browse "Juniors" they see the same list. Do you want age-group labels or filters (for example 8U, 10U, 12U, High School), or is the clinic name enough?
*Default: the clinic name carries it, no extra filters.*
*DEFERRED 2026-08-27 (0007 §6): juniors return November or spring; nothing to decide now.*

**13. Why is clinic location hidden from players?**
We are following the rule, we just want to make sure we understand it. Is it because everything is at FXE so the location is obvious, or is there another reason?
*ANSWERED 2026-08-02 (decision 10): FXE is a member club; location appears nowhere player-facing.*

**14. What happens to a clinic after it happens?**
Does it just disappear from the player's list automatically at the end time? Do you ever need to mark it complete or take attendance?
*Default: it moves to Past automatically at the end time. No attendance in v1.*
*CONFIRMED 2026-09-16: "Correct."*
*Default built, with one difference: a finished clinic drops off the players' list (no Past section); Tara's Manage list has Past. Re-asked as 09-12 short-list item 10.*
*Update 2026-09-21: a PAST section was added under My Clinics (`my_past_clinics`, migration 20260921000004), showing each player their own outcome: Played · $18, Played, No-show, Canceled, Canceled late. Tara's Manage list has Past too.*

---

## E. Payment

**15. Confirming: price is per clinic, per player, and the app only tracks a Paid yes/no checkbox.**
No packages, no punch cards, no monthly billing, no running balance.
*Default: yes, exactly that.*
*SUPERSEDED 2026-09-12 (decision 0009): still per clinic per player, but a card on file and a payments ledger now exist; see §I.*

**16. Where should your payment info appear?**
Venmo handle on every clinic page, only in the unpaid reminder message, or in both?
*Default: both, and we will put the exact text you give us.*
*ANSWERED 2026-08-02 (decision 11): her exact Zelle/Venmo line; shown in both places.*
*SUPERSEDED 2026-09-21 and 2026-09-26 (decisions 0013, 0015 §8): card only, so the line is shown nowhere; her string stays in `app_settings` behind `zelle_allowed` false.*

**17. If you cancel a clinic that people already paid for, does the app need to do anything?**
*Default: nothing. The Paid checkbox stays as it was and you handle refunds or credits outside the app.*
*Re-asked as Q31 with the opposite default now that cards exist; Q31 governs. Today cancel_clinic refunds nothing.*

---

## F. Messages and notifications

**18. If you send a clinic message to only the Unpaid players, should it stay visible on the clinic page to everyone afterwards?**
The guide says every message stays on Clinic Details for later reference, but it also says messages can be targeted at one group. Those two rules collide.
*Default: a targeted message is only ever visible to the group you sent it to. Messages sent to Everyone are visible to everyone.*
*ANSWERED 2026-08-02 (decision 12): a targeted message is visible only to its group. Built.*

**19. Push notifications are the only way the app reaches anyone. If a player denies notification permission at signup, they get nothing, including clinic cancellations and your invitations.**
Do you want a flag on their profile so you can see who has notifications turned off and text them the old way?
*Default: yes, we will show you a small "notifications off" indicator on the player profile.*
*OVERRULED 2026-08-02 (decision 13): Tara does not want to see who has notifications off. No marker, no column. The app tells the player instead, at sign-up and whenever permission is denied.*

**20. What should each notification actually say?**
There are about ten of them: invitation received, you're in, clinic canceled, clinic time changed, unpaid reminder, new news post, player canceled (to you), player accepted (to you), player declined (to you), invitation still unanswered. Write them how you want them to read, or tell us to draft them and you will edit.
*Default: we draft, you edit.*
*ANSWERED 2026-08-02 (decision 14) and 2026-08-27 (0007 §4): she wrote them; docs/notifications.md holds them verbatim. First person OK, "personal but not cheesy".*

---

## G. How you work

**21. Do you want to run the admin side from your phone, or would you rather do the weekly setup on a laptop?**
The guide specs a phone admin. Honest read: creating a week of clinics, searching players, and assigning courts are all noticeably better on a bigger screen. We can build a simple web admin you open in a browser, keep everything in the phone app, or do both (phone for game-day actions, laptop for setup).
This is the single biggest question on this list. It changes what we build.
*ANSWERED 2026-08-02 (decision 1): both. Built: Manage tab on the phone, web admin for setup.*

**22. Will there ever be a second admin, like an assistant coach?**
Not building it now either way. We just want to know whether to design for it so it is cheap later.
*Default: design for it, build one admin.*
*Default built (accounts.role). Not confirmed; nothing to build.*
*ANSWERED 2026-09-22 and 2026-09-28 (decisions 0016, 0024, 0025): Tara stays the only admin, "a super admin above the pros"; pros get their own role (today's rosters, Came / No-show, nothing financial), built so one pro can be given more later.*

---

## H. Business and legal

**23. Whose Apple Developer account does this app live under, and who owns the App Store listing?**
Volee is under John's account. FXE should probably be its own, under FXE or under you. This has to be settled before we can submit.
*ANSWERED 2026-08-02 (decision 16): FXE Tennis, LLC. Enrollment in review. Alex's own Apple ID has no developer account; he holds John's Volee login and it is deliberately not used for FXE (an Individual account shows John as the seller). Decided 2026-08-16 and 08-19.*

**24. The app stores children's first name, last name, and age under a parent account. Does FXE have parent consent language already, from club registration forms or waivers?**
Apple requires a privacy policy URL and an accurate privacy declaration, and apps handling kids' data get looked at more carefully. We need to know what already exists so we are not writing policy from scratch.
*DEFERRED with juniors (0004, 0007 §6). Short-list item 12. The adult waiver was answered by question 45 (decision 0013, 2026-09-21); parent consent waits for juniors.*

**25. Who writes the privacy policy and terms of service, and is there an FXE website we can host them on?**
*HALF ANSWERED 2026-08-02 (decision 16): reuse Volee's policy. Short-list item 13.*
*ANSWERED 2026-09-27 (checklist C6): Tara approved the policy ("looks good"); published at https://fxe-tennis-admin.vercel.app/privacy.html and linked from Profile in the app.*

**26. Final logo asset and exact brand colors.**
We need the gator-with-tennis-ball logo as a PNG or SVG with a transparent background, and the exact navy, cream, and green you want (hex codes if the club has them, otherwise send an image and we will pull them).
*ANSWERED 2026-08-02/08-12 (decisions 15, 22, 23): crossed-racquets mark (in repo), her hex codes in Brand.swift. The cream ground is settled too: Kat's style guide (2026-09-22, `docs/style-guide.md`) set porcelain #F2F0EC, with Tara's cream-to-warmer-cream gradient on top; the mark is in colour since decision 0032.*

---

## One correction we are making on our own

The guide says a child profile stores **age**. We are going to ask for **birthday** instead and calculate age from it. Reason: a stored age is silently wrong within a year, so a 9 year old stays 9 in your directory forever. Parents type a birthday once and the age is always right. The form will say "Birthday" instead of "Age". Tell us if you would rather it ask for age anyway.
*(Moot until juniors return; the column already stores a birthday.)*

---

## I. Payments and cancellations (added 2026-09-12)

Context: Tara wrote that seven players canceled an hour before a clinic and she
wants to charge them but feels bad sending Venmo requests. Charging someone
without them tapping anything means keeping a card on file at sign-up, which
players agree to once. Apple takes nothing on this (clinics are a real-world
service); Stripe takes about 3% per card payment. Every question below has a
default we would otherwise pick, so "yes" is a complete answer.

**27. Cancellation cutoff: how close to the start is a cancellation charged?**
*ANSWERED 2026-09-12: 4 hours, honor system (decision 0010). **SUPERSEDED 2026-09-21 (decision 0013): 3 hours** ("3 hours instead of 4. Otherwise good"), which is also the registration close. Free before 3 hours; inside them it is a late cancellation with the full fee. The emergency note of 0010 was dropped by 0012 (2026-09-16), and the courtesy by 0013.*

**28. Is the late-cancellation charge the full clinic price, or a fixed amount?**
*Default: full price of that clinic ($18/$23 or $22/$28).*
*ANSWERED 2026-09-16 (decision 0012): "Full price as you listed - yes, def full."*

**29. A no-show, meaning they never canceled and never came: charged the same as a late cancel?**
*Default: yes, same as a late cancel, marked by you after the clinic.*
*ANSWERED 2026-09-16 (decision 0012): full fee, marked by her on the clinic list, charged with the others.*

**30. Player Pool and Response Needed players who drop out: charged anything?**
*Default: never. Only You're In! players owe money.*
*ANSWERED 2026-09-12 and 2026-09-16 (decisions 0010, 0012): never. A Pool or Response Needed row holds no spot, so leaving it is not a late cancel and nothing is charged; `late_cancellation.sql` asserts it.*

**31. When YOU cancel a clinic, does everyone get an automatic refund of anything already paid?**
*Default: yes, automatic, same day, no action from you.*
*ANSWERED 2026-09-16 (decision 0012): no refunds, because nothing is charged before the clinic ends.*

**32. Card on file at sign-up: every player must add a card before they can register?**
*Default: yes. A player without a card can browse but not register. Members you trust can still pay Zelle if you mark them paid by hand.*
*ANSWERED 2026-09-16 (decision 0012): "Gosh I say yes."*
*Built 2026-09-16: `app_settings.card_required` is `true` and `register_for_clinic` raises `card_required`; the app says "Add a card on your Profile to register." The gate is inert until `payments_enabled` is true.*

**33. When is the regular clinic fee charged: at registration, or after the clinic?**
*Default: charged when they land in You're In! (or accept an invitation), refunded automatically if they cancel before the cutoff.*
*ANSWERED 2026-09-16 (decision 0012): after the clinic, everyone who came.*

**34. Should the app ever charge a card without you seeing it first, or should every charge wait for your tap?**
*Default: the regular fee is automatic; a late-cancel or no-show charge waits for your tap on the roster, so you can waive it for a good reason.*
*ANSWERED 2026-09-16 (decision 0012): the courtesy is automatic; the charge is her one tap per clinic (question 43 confirms the tap).*
*The automatic courtesy in that answer was withdrawn 2026-09-21 (decision 0013); the tap is confirmed by question 43.*
*SUPERSEDED 2026-10-02 (decision 0037): still her tap and nothing automatic, but one tap per person (a Charge button on each row after the clinic), not one per clinic.*

**35. Do you want Zelle to stay as an option once cards work?**
*Default: yes, for members who prefer it; you mark those paid by hand as today.*
*ANSWERED 2026-09-21 (decision 0013 §3): no. "Everyone using the app has to input a credit card." `zelle_allowed` is false; the Paid toggle and reminder are hidden.*

**36. Stripe account: can you create one at stripe.com this week? It asks for your bank account, a business address, and your SSN or an EIN. Your personal details work now; it can switch to the LLC later.**
*Default: you create it and Alex adds the two keys to the app; nobody else ever sees them.*
*ANSWERED 2026-09-16: she gave Alex the business details directly. They live in Stripe's form and nowhere else.*

**37. The exact sentence a player reads when they add a card and agree to the cancellation rule. Your words, or shall we draft one for you to edit?**
*Default: we draft, you edit, nothing ships until you say so.*
*ANSWERED 2026-09-16 (decision 0012): her text ships verbatim, marked for her edit: "Your card will only be charged for late cancellations or no-shows. Cancel at least 4 hours before clinic and you will not be charged." Note: her regular-fee answer (Q41) charges every attendee, so this sentence understates what the card is charged for; question 46.*
*SUPERSEDED 2026-09-21 by her question-46 rewrite (decision 0013), which is what ships: "Your card will only be charged after the clinic you attended, late cancellations, or no-shows. Cancel at least 3 hours before clinic and you will not be charged."*

## J. After Tara's 4-hour answer (added 2026-09-12)

Her words: *"honor system for canceling, unless it's an emergency, someone sick
in your household, etc ... very concise message - the threshold will be 4
hours, so before 4 hours anything can be cancelled but after that you have to
say it's an emergency to cancel."* These are the gaps that remain.

**38. Inside 4 hours, is saying it is an emergency the ONLY way to cancel?**
*Default: yes. The app asks for the short message, and the cancellation goes through. Without the message it does not.*
*ANSWERED 2026-09-16 (decision 0012): no. The emergency claim is gone; inside 4 hours the cancel goes through, the note is optional, and the app applies one courtesy per 90 days.*
*SUPERSEDED 2026-09-21 (decision 0013): no courtesy at all (`courtesy_cancel_days = 0`), and the window is 3 hours.*

**39. Emergency cancels: never charged, or yours to decide one by one?**
*Default: yours. The roster shows the message next to the name and a Charge button. Nothing is charged unless you tap.*
*ANSWERED 2026-09-16 (decision 0012): the app applies the courtesy; after it is used the full fee applies, and she can still not charge a row.*
*SUPERSEDED 2026-09-21 (decision 0013): "No courtesy anymore." The full fee applies every time; she can still skip a row when she charges.*

**40. The sentence the app shows inside 4 hours, above the message box. Your words?**
*Default: we draft, you edit, nothing ships until you say so.*
*ANSWERED 2026-09-16 (decision 0012): her text ships verbatim, marked for her edit: "This cancellation is within 4 hours of clinic and the full clinic fee will apply. If there are circumstances you'd like us to consider, please leave a note below."*
*Amended 2026-09-21 (decision 0013) to three hours; ships verbatim: "This cancellation is within 3 hours of clinic and the full clinic fee will apply. If there are circumstances you'd like us to consider, please leave a note below."*

**41. The regular clinic fee: charge the card automatically when someone is In, or keep Zelle as the normal way to pay and use the card only for late cancels and no-shows?**
*Default: card automatically when they are In (question 33). Say "Zelle stays normal" and the card is only for the late ones.*
*ANSWERED 2026-09-16 (decision 0012): "I want to charge everyone's card everytime they come to clinic", after the clinic is over.*

**42. Courts stay on reservemycourt.com for now, nothing to build there in v1?**
*Default: yes. It goes on the list for later, with the rest of the club (treats, pool, merch, cabanas).*
*ANSWERED 2026-09-16: "Correct."*

## K. After Tara's 2026-09-16 answers (decision 0012)

**43. Charging after a clinic: you tap "Charge clinic" once you've marked any no-shows, or should the app charge everyone automatically at the end time?**
*Default: your tap. Nothing is charged until you press it, and the roster shows who will be charged what.*
*ANSWERED 2026-09-21 (decision 0013): "I'll do this - I'll tap charge - app does nothing automatically w payments." Built as her tap.*
*SUPERSEDED 2026-10-02 (decision 0037): Charge clinic is gone from both screens; she taps Charge on each person after the clinic.*

**44. The one courtesy every 90 days covers a late cancellation only; a no-show is always the full fee. Right?**
*Default: yes, as your policy lists them separately.*
*ANSWERED 2026-09-21 (decision 0013): "No courtesy anymore." The courtesy is switched off entirely (courtesy_cancel_days = 0).*

**45. The waiver page you sent is the tennis camp (parent/guardian) form. Is there an adult version for clinics, or should the app show that one?**
*Default: we show nothing until there is an adult version; juniors are later anyway.*
*ANSWERED 2026-09-21 (decision 0013): "Sent to you in text": FXE_Adult_Tennis_Participation_Waiver.docx, version September 2026, in `docs/copy.md` and the `waivers` table; signed in the app before the first spot.*

**46. Your card sentence says the card is charged only for late cancellations and no-shows, but every attendee's card is charged after each clinic. Rewrite, or keep and let the cancellation policy explain?**
*Default: one sentence: "Your card is charged after each clinic you attend. Late cancellations and no-shows are charged the full fee; the policy explains."* (ours, needs your words)
*ANSWERED 2026-09-21 (decision 0013), her sentence: "Your card will only be charged after the clinic you attended, late cancellations, or no-shows. Cancel at least 3 hours before clinic and you will not be charged." Ships verbatim.*

**47. The note only you see, at level entry: should it show on your roster next to the rating, or only on the player's page?**
*Default: both, short.*
*ANSWERED 2026-09-21 (decision 0013): "Both." search_players returns it; the roster row and the player page show it.*

**48. Deleting an account. Apple requires a "Delete my account" button. When a player deletes theirs, should their history and payment record stay with you with the name removed, or go entirely?**
*Default: the rows stay, the name, phone and email are blanked (a paid clinic in March should still add up in Money in April). Status: answered 2026-09-21 (decision 0013).*
*ANSWERED 2026-09-21 (decision 0013): "Keep their history." Built: delete_my_account() plus the delete-account edge function.*

**49. A Saturday clinic opens with the week before it: the Thursday nine days out for members, the Friday for everyone. Right?**
*Default: yes, that is what is built (decision 0001; the first of the three open points under "Open questions on the window rule" in CLAUDE.md). Status: answered 2026-09-21 (decision 0013).*
*ANSWERED 2026-09-21 (decision 0013): "Yes. But no Saturday clinics. The 'week' starts on a Sunday to Friday. Membership opens Thursday Sept 1 for clinics Sunday, Sept 4th - Friday, Sept 9th." Confirms decision 0001 as built; Saturday is theoretical.*

**50. A short week, say clinics only Monday to Wednesday over a holiday, still opens the Thursday and Friday before. Right?**
*Default: yes, built that way. Status: answered 2026-09-21 (decision 0013).*
*ANSWERED 2026-09-21 (decision 0013): "Yes."*

**51. "Smart. Simple. Built for Tennis." under the logo on the sign-in screen came from the AI mockups, not from you. Keep, change, or drop?**
*Default: drop it; the logo needs no caption. Status: closed 2026-10-11: the line is not in the app; the sign-in header carries "Let's Play." (decision 0016 §7).*
*ANSWERED 2026-09-21 (decision 0013): "Let's play!" on the Questions tab, "Let's Play." on the Words tab. The Words version ships; question 55 confirms which.*

## L. After her review of every word (added 2026-09-21)

**52. Under your membership line on Edit details the app says "Set by Tara". You wrote "Do we need anything?" Drop the caption, or keep it so a player knows why they can't change it?**
*Default: keep it. Status: superseded by 70, answered 2026-09-28 (decision 0024): the caption is removed from every player screen; membership shows with no caption.*
*ANSWERED 2026-09-22 (decision 0016): "I'm confused by this. Let's talk". Replaced with "Only Tara can change this."; question 70 shows it to her, and Alex raises it when they talk.*

**53. After a player messages you inside the 3-hour close, the app says "Tara has your message." You chose Change and left it blank. What should it say?**
*Default: keep "Tara has your message." Status: answered 2026-09-22 (decision 0016).*
*ANSWERED 2026-09-22 (decision 0016): keep.*

**54. "You're not registered for any clinics this week" now shows under My Clinics, which lists every upcoming clinic, not only this week's. Keep it, or "You're not registered for any clinics"?**
*Default: keep your words. Status: answered 2026-09-22 (decision 0016).*
*ANSWERED 2026-09-22 (decision 0016): keep.*

**55. The line under the logo: "Let's Play." or "Let's play!"?**
*Default: "Let's Play." Status: answered 2026-09-22 (decision 0016).*
*ANSWERED 2026-09-22 (decision 0016): "Let's Play.", kept.*

**56. Your cancellation policy text still says 4 hours, the courtesy paragraph, and the emergency email. The app shows only your two sentences today. Do you want the block rewritten (3 hours, no courtesy) shown somewhere, and if so, where and in what words?**
*Default: not shown until you rewrite it. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*WITHDRAWN 2026-09-27: the default stands and is not re-asked. Alex, 2026-09-27: "why tf are we giving her so many if she did this like last week". Round four asks only what is still open.*

**57. "Cards aren't set up yet." (before Stripe is connected): you wrote "Stripe needs to be connected". Was that a note to us, or the words a player should see?**
*Default: a note to us; the line disappears once Stripe is live. Status: answered 2026-09-22 (decision 0016).*
*ANSWERED 2026-09-22 (decision 0016): "Let's only do if stripe is connected". Read as a note to us; the line shows only while Stripe is not connected, and it is connected.*

## M. After the Final Updates (added 2026-09-26, decision 0015)

**58. The board's 10%: of what was collected by card, or of full clinic prices? Before or after Stripe's fee?**
*Default: 10% of what was collected, before Stripe's fee. The report shows both bases. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*MERGED 2026-09-27 into question 73.*

**59. Home when a player has exactly one clinic of their own: that clinic on top and the open clinics listed under it (built), or only their clinic and the blue button?**
*Default: as built. With two or more, only their clinics and the blue button. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*WITHDRAWN 2026-09-27: the default stands and is not re-asked. Alex, 2026-09-27: "why tf are we giving her so many if she did this like last week". Round four asks only what is still open.*

**60. Back-to-back 105s: the 48 hours count from the start of the earlier 105 that day, so in your example both unlock Friday 4:30 for the Sunday 4:30 and 6:00. Right?**
*Default: yes, built that way, counted on the clock: two days earlier at the same time, so on the weekends the clocks change it is still Friday 4:30, not 3:30 or 5:30. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*MERGED 2026-09-27 into question 74.*

**61. Does a Player Pool spot count as "signed up" for the 105 rule, or only You're In!?**
*Default: any spot counts, Pool included, since non-members join the Pool. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*MERGED 2026-09-27 into question 74.*

**62. Is it only 105s, or any two clinics on the same day?**
*Default: only 105s (a clinic with 105 in its name or category). Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*MERGED 2026-09-27 into question 74.*

**63. The words a non-member sees when the rule stops them.**
*Default until you write it: "Non-members can take one 105 a day until 48 hours before." Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*MERGED 2026-09-27 into question 74.*

**64. Could you send the court photo as the original file?** The one in the message is a screenshot and looks soft on a full screen.
*Default: keep the screenshot until then. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*MOVED 2026-09-27 to Alex (docs/for-alex.md §9): a request for a file, not a question.*

**65. The card box says "I give permission for my card to be charged", your exact words. Keep, or longer?**
*Default: keep. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*WITHDRAWN 2026-09-27: the default stands and is not re-asked. Alex, 2026-09-27: "why tf are we giving her so many if she did this like last week". Round four asks only what is still open.*

**66. A player who added a card before the permission box existed (nobody today; cards could not be added until Stripe is connected) has no permission on record. Charge them anyway, or ask them to tick the box first?**
*Default: ask first; nobody is in this position yet. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*WITHDRAWN 2026-09-27: the default stands and is not re-asked. Alex, 2026-09-27: "why tf are we giving her so many if she did this like last week". Round four asks only what is still open.*

**67. Someone is refunded in September for an August clinic, after August's report went to the board. Should the refund come off August (the report you already sent changes) or off September?**
*Default today: it comes off August, the month of the clinic, and the report prints the time it was run so a re-run can be explained. Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*MERGED 2026-09-27 into question 73.*

**68. Do late-cancel and no-show fees count toward the board's 10%?**
*Default: yes, they are program income; the report shows them under "Collected by card" but not under "Fees at clinic prices". Status: closed 2026-09-27: answered, merged into 69 to 79, or withdrawn (decision 0016; CLAUDE.md changelog 2026-09-27 evening).*
*MERGED 2026-09-27 into question 73.*

## N. Round four, only what is still open (added 2026-09-27, decision 0016)

Round three repeated 120 strings and 17 questions she had mostly answered on
2026-09-22 (nobody had read her answers; decision 0016). Round four is the
new and changed words and these questions, nothing else.

**69. "Need Help?" at sign-up: you marked it Change with no new words. It now says "Rating Guide", the name of the chart it opens. OK?**
*Default: "Rating Guide". Status: answered 2026-09-28 (decision 0024).*

**70. Beside a player's membership on Edit details it said "Set by Tara" and you wrote "I'm confused by this. Let's talk". It now says "Only Tara can change this.", because members can't change their own membership (you can, on their profile). OK?**
*Default: "Only Tara can change this." Status: answered 2026-09-28 (decision 0024): "Remove “set my Tara” from view by user." The caption is gone from every player screen; membership still shows ("FXE Member" / "Non-member").*

**71. You and the pros. You wrote that only you charge people and see the money, and the pros can see the clinic list and mark no-show and late cancellation. Who are the pros who need a login, and can they also: set courts, message a clinic, invite from the Player Pool, add a walk-up, see your private notes on players?**
*ANSWERED 2026-09-28 (decision 0024): only she sees everything; pros see who is coming to that day's clinics, mark Came / No-show and late cancellations, never invite from the Pool, never see anything financial. Four pros named (kept on hosted, not here: the repo is public). "Eventually I will have [one pro] see more and [another pro] see more" (the two names are on hosted with the rest).*

**72. Guests who don't have the app. You wrote the member who brings them gets charged. Proposed: you (or a pro) add the guest to the clinic from the laptop, pick which member brought them, and after the clinic that member's card is charged the guest's fee. Which price does the guest pay, member or non-member? Do they take a spot like anyone else?**
*HALF ANSWERED 2026-09-28 (decision 0024): the guest always pays the non-member price, billed to the member who brings them, through an "Invite a friend" button that shares the app or asks her to add the friend by name. Flow in `docs/archive/guests.md`; the sentence telling the member they will be charged is question 93.*
*ANSWERED 2026-10-12 (decision 0040, questions 93 and 95): guests are parked, "Until this becomes an issue, none of the above"; a guest gets the app like anyone. Her sentence for the member (93) is kept in `docs/copy.md` for when guests come back (roadmap, Parked).*
*SUPERSEDED 2026-11-07 (question 144, decision 0052): a guest is a first and last name Tara adds to one clinic; the app never charges anyone for them and she collects payment herself.*

**73. The board's 10% (was 58, 67, 68). The report shows 10% of what players actually paid by card that month, late-cancel and no-show fees included, before Stripe's fee, and a refund comes off the month of the clinic. Right?**
*Default: as stated, which is what is built. Status: answered 2026-10-12: "Correct" (decision 0040).*

**74. Back-to-back 105s (was 60 to 63). As built: a non-member who holds any spot in a 105 that day (Player Pool included) cannot take a second 105 that day until 48 hours before the first one starts, clock time; only 105s count; they see "Non-members can take one 105 a day until 48 hours before." Right, and are those the words?**
*ANSWERED 2026-09-28 (decision 0024): "Correct." As built.*

**75. How do members find out about the app, and from which week do you stop taking sign-ups by text?**
*ANSWERED 2026-09-28 (decision 0024): all sign-ups by email now; she wants a QR code and will email the membership about the app. "If the app is ready before the party - let’s do it." The party moves to 2026-11-06.*

**76. When a member is stuck or has a question about a charge, how should the app tell them to reach you?**
*ANSWERED 2026-09-28 (decision 0024): "Yes": a Contact Tara link on Profile, emailing fersctennispro@gmail.com.*

**77. When someone deletes their account, we keep their signed waiver (typed name, email and date) as the club's record in case of an injury claim, and the privacy policy will say so. OK?**
*ANSWERED 2026-09-28 (decision 0024): "Yes". As built.*

**78. If a player's card is declined after a clinic, should the app tell them to update their card, and can they keep signing up meanwhile?**
*ANSWERED 2026-09-28 (decision 0024), changing the default: "Cannot sign up without proper, transactional card. App needs to tell them why their card isn’t working, yes." After a decline the player cannot register until they save a card again, and the app shows the reason.*

**79. When you take someone out of a clinic, take back an invitation, or put someone in yourself, should the app tell them?**
*ANSWERED 2026-09-28 (decision 0024) for taking back an invitation, with her words: "The levels didn’t line up for this clinic, so we’ve released your spot. We keep each court close in level so everyone gets a great practice. We’ll catch you at the next clinic!" Taking someone out of You're In! is question 92.*

## O. From the money fixes (added 2026-09-27, decisions 0018 and 0019)

**80. Someone cancels late and you then put them back in the same clinic: do they pay once or twice?**
*ANSWERED 2026-09-28 (decision 0024): "Once always". As built.*

**81. When a player texts you inside 3 hours that they can't come and you tap Late cancel, the full fee applies, the same as a late cancel in the app, and a plain Remove stays free. Right?**
*Default: yes, as built (her own words, 2026-09-22: pros "can label them as no show, late cancellation"). Status: answered 2026-10-12: keep the name on her list with a red "Late cancellation" flag and decide later; built (decision 0040).*

**82. If you cancel a clinic (say for rain), should anyone who had already canceled late for it still be charged?**
*ANSWERED 2026-09-28 (decision 0024): "Never charged". As built.*

**83. A card is declined and you decide not to chase it: how do you want to clear it from your list?**
*ANSWERED 2026-09-28 (decision 0024): a Resolved button that clears the row, for her only. The payment's history keeps the decline.*

**84. Someone plays a clinic, then deletes their account before you tap Charge: charge that clinic first, or let it go?**
*ANSWERED 2026-09-28 (decision 0024): "Let it go." As built.*

**85. Clinics charged during the test weeks, before real money is switched on: charged again for real after the switch?**
*Default: no, test charges stay as they are. Status: answered 2026-10-12: "Yes" (decision 0040).*

**86. After you charge a clinic, should Stripe email each player a receipt?**
*ANSWERED 2026-09-28 (decision 0024): "No receipts".*

**87. On the laptop, This week starts fresh every Sunday; last week's clinics move under Show earlier, except one you still need to charge. Right, or keep last week visible through Monday?**
*Default: as built. Status: answered 2026-10-12: "Yes" (decision 0040).*

## P. From wiring her notification words and the Payouts card (added 2026-09-28, decisions 0021 and 0022)

**88. Your "You're all set" message names the day ("on Thursday at 9:00 AM"). For a clinic a week or more away, should it also say the date ("on Thursday, Oct 8 at 9:00 AM")?**
*ANSWERED 2026-09-28 (decision 0024): not relevant, nobody can sign up that far ahead. The day only.*

**89. If a player's bank takes back a clinic fee (a chargeback) and the bank sides with the player, should the app un-mark them as Paid on your roster?**
*ANSWERED 2026-09-28 (decision 0024): "What you said yes". Paid stays.*

**90. When you approve a late request, the player gets "You're in for {clinic}." Should it be your "You're all set…" message instead?**
*ANSWERED 2026-09-28 (decision 0024): "You’re in for". The current line.*

**91. Someone taps Accept on your invitation after the clinic has already started. Let them in, or say no?**
*ANSWERED 2026-09-28 (decision 0024): "Correct". An Accept works until the clinic ends.*

## Q. After round four (added 2026-09-28, decision 0024)

**92. When you take someone out of You're In! yourself, should they get a message? Your "released your spot" words fit an invitation you take back, but not someone who asked you to drop them.**
*Default: nothing is sent for a removal from You're In! until you give the words. Status: answered 2026-10-12: she does not take people out of You're In!; nothing sent, as built (decision 0040).*

**93. When a member brings a guest, what should the app tell the member about being charged? You wrote that they should be told they "will be charged for their guest".**
*Default: nothing is built until you give the sentence (the guest feature waits on it). Status: answered 2026-10-12: "Your card will be charged for your guests clinic rate", kept for the guest feature (decision 0040).*

**94. When you take an invitation back, the player now gets your words ("…so we’ve released your spot… We’ll catch you at the next clinic!"). Today they also go back into the Player Pool for that clinic. Should they come off the clinic altogether instead?**
*Default: back into the Player Pool, as Cancel Invite has always done, until you say. Status: answered 2026-10-12: back to the Pool, as built (decision 0040).*

**95. Every player signs your waiver in the app before they can sign up. A guest a member brings, who never installs the app, never signs it. Should the member sign for their guest, should the guest sign a paper waiver at the club, or can a guest not play until they have signed?**
*Default: the guest feature is not built until you answer (`docs/archive/guests.md`). Status: answered 2026-10-12: none for now, not an issue (decision 0040).*

## R. Your pros (added 2026-09-28, decision 0025)

The pro login is built as you described: pros see who is coming to that day's clinics and mark Came, No-show or a late cancellation, and nothing about money. Five small things it had to decide; each has the answer we built, so "yes" is enough.

**96. Do your pros sign your waiver and add a card, like any member, when they sign up?**
*Default: yes, a pro is a member who also has the Today screen. Status: answered 2026-10-12: "No", built: pros skip the waiver and the card step (decision 0040).*

**97. When a pro marks someone No-show or a late cancellation, do you want a notification?**
*Default: no, you see it on the roster and it is charged when you tap Charge clinic. Status: answered 2026-10-12: "No" (decision 0040).*

**98. Can a pro add a short note when they mark a late cancellation (only you read it)?**
*Default: yes, optional, the same as your own note. Status: answered 2026-10-12: "Yes", as built (decision 0040).*

**99. After you have charged a clinic, can a pro still change who came or who canceled late?**
*Default: no, only you can then; the pro sees that it is locked. Status: answered 2026-10-12: "No" (decision 0040).*

**100. If someone disputes a No-show, do you need to know whether you or a pro marked it?**
*Default: not recorded today (it would take a small change to keep). Status: answered 2026-10-12: "No" (decision 0040).*

## S. Foxcroft's share (added 2026-09-29)

Tara, 2026-09-29: *"Sorry I pay Foxcroft 10% of revenue. But asking I pay them 8% revenue instead since stripe will take 2.9% of every transaction. So when the app records how much I owe them I'm hoping it's 7 or 8% and not 10%"*

**101. When Foxcroft agrees a number, what is it? You can also set it yourself: Money tab, Board report, "Foxcroft share %", then Save.**
*Default: 10 until you change it (built 2026-09-29, `20260929000004`; only you can see or change it). Status: open: a meeting with Foxcroft on 2026-10-12, "Hoping it's 8%"; she sets it herself (decision 0040).*

## T. Half a clinic (added 2026-10-03)

Tara, 2026-10-03: *"sometimes maybe three times a year we do a clinic and we only get in half of the clinic. I want to still be able to charge half. Is there a way to implement this it's not incredibly necessary but sort of."* Written down, not built (Alex, 2026-10-02: player-facing work first). Built 2026-11-07 (decision 0053).

**102. When a clinic is cut short, is it half for everyone in it, or do you pick a price per person?**
*ANSWERED 2026-10-04 (Tara, via Alex: "yes"): one "Half clinic" switch on the clinic after it ends; every Charge button on it then reads half ($9 instead of $18). Built 2026-11-07 as "Charge half (rain)" (decision 0053; a no-show and a late cancel still pay full, per 103).*

**103. On a half clinic, does a no-show or a late cancel still pay the full fee, or half too?**
*ANSWERED 2026-10-04, in the same "yes": a no-show and a late cancel still pay the full fee.*

**104. Is it always exactly half, or sometimes another amount?**
*ANSWERED 2026-10-04, in the same "yes": half.*
## U. Cancellations at a glance (added 2026-10-04)

Tara, 2026-10-04: *"I wanna make sure that the app can keep track of how many people have canceled their clinic that they sign up for. So everyone's profile may be something that only I can see of course shows me how many times they've signed up and canceled. I don't wanna bring those people from the pool as often as somebody that never cancels."*

Already built (decision 0027 §1): beside every Player Pool name, only to you, "12 played, 1 no-show, 2 late cancels". It does not yet count cancels made in good time.

**105. Should that line also count every cancel, early ones too, e.g. "12 played, 5 canceled (2 late), 1 no-show"?**
*Default: yes, on the Pool line and on each player's page in Players. Status: answered 2026-10-12: "Yes", built (decision 0040).*

## V. Two money edges from the 2026-10-04 review

**106. If someone cancels late and you decide not to charge them (a family emergency), should you be able to clear that fee?** Today you can take a sick player off the roster so they are never charged, but someone who already canceled late cannot be taken off, so their fee stays on your "not charged yet" list.
*Default: yes, a "Waive" button beside a late cancel, after the clinic. Status: answered 2026-10-12: "Yes", built: Waive with Undo (decision 0040).*

**107. When someone in the Player Pool accepts your invitation from their lock screen, should they need a card saved first, like everyone who registers?** Today someone who joined the Pool before cards were required could accept without one, and then there is nothing to charge after the clinic.
*Default: yes, accepting asks for a card the same way registering does. Status: answered 2026-10-12: "Yes", built (decision 0040).*

**108. When you refund someone, is it always the whole fee, or do you sometimes give part back?**
*Default: the whole fee only, as today. Status: answered 2026-10-12: "Whole", as built (decision 0040).*

## W. The note when they register (added 2026-10-11, decision 0039)

Built as you asked: a box above Register with your example and "Only Tara sees this". You see the note under the person's name on your roster, phone and laptop.

**109. Can players change or delete their note after they register, up until the clinic starts?**
*Default: yes. Status: open, asked 2026-10-11.*

**110. Should the notes print on the court sheet?** Paper left on a bench could be read by others.
*Default: no, the notes stay on your screen only. Status: open, asked 2026-10-11.*

**111. Do you want a notification when someone writes a note, or is seeing it on the roster enough?**
*Default: the roster is enough, no notification. Status: open, asked 2026-10-11.*

**112. Should your pros see the notes too, since they help run the courts?**
*Default: no, only you. Status: open, asked 2026-10-11.*

## X. Edges found in the 2026-10-12 review

Five things the app does today that nobody has asked you about. Each has the
answer we would pick, so "yes" is enough.

**113. You change a clinic's length after people have signed up (say 60 to 90 minutes). Do the people already in pay the new price, or the price they signed up at?**
*Default: the price they signed up at (that is what the app does today; the new price applies to anyone who signs up after the change). Status: open, asked 2026-10-12.*

**114. Someone deletes their account less than 3 hours before a clinic they are in. Is that a late cancellation, with the fee?**
*Default: yes, the same as any late cancel. Status: open, asked 2026-10-12.*

**115. You change someone between member and non-member after they signed up for a clinic. Do they keep the price they signed up at?**
*Default: yes, the price they signed up at. Status: ANSWERED 2026-11-11 by her report ("is a member and getting charged nonmember prices"): a membership change moves every registration on a clinic not yet over and not charged to the new price, both ways; an ended clinic keeps its price (decision 0055).*

**116. Stripe shows Foxcroft's club address as FXE's support address on card statements and receipts. Is that all right?**
*Default: yes. Status: open, asked 2026-10-12.*

**117. North Carolina sales tax: no tax is charged on clinic fees today. Do you need any?**
*Default: none. Status: open, asked 2026-10-12.*

## Y. Registration by clinic type (added 2026-10-16, decision 0041)

Her email of 2026-10-15 settles most of it; these are the gaps, each with
what is built until she answers.

**118. For clinics that are not a 105, when you pick someone from the Waitlist, do they also get the 1-hour offer to accept, or are they just in?**
*Default: the same 1-hour offer as a 105. Status: ANSWERED 2026-11-04 (decision 0047): before clinic day, every clinic, the player is moved straight in; on clinic day it is an invitation they accept. Whether that invitation runs out is question 141.*

**119. If you offer a spot less than an hour before the clinic starts, should the offer end at the clinic's start time?**
*Default: yes, it ends at the start. Status: folded into question 141 (2026-11-05): no invitation expires today (hard rule 2).*

**120. Does the 3.0+ approval apply to anyone rated under 3.0 (2.0 as well as 2.5)?**
*Default: yes, anyone under 3.0. Status: open, asked 2026-10-16. Built as the default (decision 0048: any player rated below a clinic's level asks; 0049 removes the minimum on beginner clinics).*

**121. Which clinics need approval: every clinic with "3.0+" in its name (Ladies 3.0+, Men's 3.0+, and a Coed 3.0+ if you ever make one)?**
*Default: yes, any clinic named "3.0+", approved per category (Ladies, Men's, Coed separately). Status: open, asked 2026-10-16. Built 2026-11-05 (decision 0048) per LEVEL instead, any clinic with a level in its name (4.0 too, her text of 2026-11-04); question 135.*

**122. Without approval, can a 2.5 player still join the Waitlist for a 3.0+ clinic, or only request approval?**
*Default: only request approval; no sign-up until approved. Status: open, asked 2026-10-16. Built as the default (decision 0048): no Register and no Waitlist until approved.*

**123. The message someone gets when you approve them: is "You're approved to attend Ladies 3.0+ clinics." right, or what would you like it to say?**
*Default: that sentence, until you change it. Status: open, asked 2026-10-16. Built as that sentence (decision 0048).*

**124. Should the word "Waitlist" replace "Player Pool" everywhere in the app, including the list you pick from when you send a clinic message, and notifications people already received?**
*Default: yes, every place it shows. Status: answered 2026-10-30 by text: "making sure it says waitlist not pool - for me and others ... Players are still seeing player pool", built on the phone, the members' site, the laptop and the two notification sentences the server writes (decision 0041). Notifications already sent keep their old words.*

**125. When an offer expires or is declined, does that person go back on the Waitlist (keeping their original sign-up time) or off it?**
*Default: back on the Waitlist with their original time, so you can offer again. Status: ANSWERED in part 2026-11-09 (decision 0054 item 7): a same-day decline is removed, not put back on the Waitlist; an invitation to someone who never asked ends on decline (decision 0051). Expiry: nothing expires today (question 141).*

## Z. Clinics by gender (added 2026-10-30, decision 0044)

Her rule, relayed by John: men see Coed and Men's clinics, women see Coed and
Ladies. Asked at sign-up, and once of everyone already signed up. Built with
these defaults; each is hers to change.

**126. Someone who has not answered yet (for example on the old app, before they update): should they see every clinic until they answer?**
*Default: yes, everything, as today. Status: open, asked 2026-10-30.*

**127. Can a player change their answer themselves later, or only you, from the Players tab?**
*Default: only you. They answer once; you can change or clear it on the Players tab. Status: open, asked 2026-10-30.*

**128. If you put a man in a Ladies clinic yourself (Add player), is that fine, and should he then see that one clinic in his list?**
*Default: yes to both. You can place anyone anywhere; the clinic you placed him in shows in his list, and the other Ladies clinics stay hidden. Status: open, asked 2026-10-30.*

**129. The words: the question says "Gender" with two buttons, "Female" and "Male". Is that how you want it, or would you rather "Ladies" and "Men"?**
*Default: "Gender", "Female", "Male". Status: open, asked 2026-10-30.*

**130. Every Ladies and Men's clinic needs its Audience set to Ladies or Men when you create it (the Audience box on the clinic form). A clinic left on Coed shows to everyone, whatever its name says. OK?**
*Default: yes; the app goes by the Audience box, never by the name. Status: open, asked 2026-10-30.*

## AA. Members and the Waitlist (added 2026-10-30)

Her text of 2026-10-30: *"And remember members are never on the waitlist
they're in automatically."* Her email of 2026-10-15 (decision 0041) said that
for a 105, *"Nonmembers and members signing up after that window join the
waitlist"*. Both cannot hold once a 105 is past its first 24 hours.

**131. A member signs up for a 105 after the first 24 hours, and there is still room. In automatically, or on the Waitlist for you to pick?**
*Default: what the app does today and your email said, the Waitlist after the first 24 hours. If your text meant every member at any time, say so and members go straight in while there is room. Status: ANSWERED 2026-10-31 (relayed by John): "members are never on the waitlist they're in automatically". In while there is room, at any time, every clinic (decision 0045). RE-ANSWERED 2026-11-06 by text: "members signing up after Friday noon should be on waitlist like rest of nonmembers. Automatically in between Thur 8am-Friday noon." Decision 0050.*

**132. A member signs up when the clinic is already full (30 of 30). Waitlist, or in anyway over the cap?**
*Default: Waitlist; the cap holds for everyone and only you can put someone over it. Status: open, asked 2026-10-30; since decision 0050 it applies only inside the member window. Her 2026-11-09 item 11 (decision 0054), "prevent … accepting people if we've reached our cap", supports the default; confirm with her or close as answered.*

## AB. The "?" page on a 105 (added 2026-10-30)

One of her pros, in the group text of 2026-10-29, with a screenshot of the
"About this clinic" page for Coed "105": *"Repetitive"*. The page shows the
clinic's own description, then a "What is 105?" box with her definition
(her suggestion of 2026-08-16, `FXETennis/Views/ClinicExplainerSheet.swift`). Her Coed 105
description already says what a 105 is, so the page says it twice.

**133. On a 105 clinic's "?" page, the clinic's description and the "What is 105?" box say nearly the same thing. Keep both, or show just one?**
*Default: show only the clinic's own description when it has one, and the "What is 105?" box only when the description is empty. Status: open, asked 2026-10-30.*

## AC. Friday noon (added 2026-11-01, decision 0046)

Her ask, relayed by John on 2026-11-01: *"she wants to switch it to friday
noon"*. Built: everyone else now opens Friday at 12:00 PM instead of 8:00 AM.

**134. Members still open Thursday at 8:00 AM, so they now get 28 hours to themselves instead of 24. Right?**
*Default: yes; you only asked about non-members. Status: ANSWERED 2026-11-06 by text: "Automatically in between Thur 8am-Friday noon" (decision 0050). Members open Thursday 8:00 AM.*

## AD. Asking to play above your level (added 2026-11-05, decision 0048)

Her asks, 2026-10-15 and by text 2026-11-04: a 2.5 asks before a 3.0+ clinic,
a 3.5 before a 4.0 clinic, she approves once. Built with her words; these are
the parts left open.

**135. One approval per level: approving someone for 3.0+ lets them into every 3.0+ clinic they can see (Ladies and Coed for a woman). Or should Ladies and Coed be approved separately?**
*Default: per level. Status: open, asked 2026-11-05.*

**136. A player with no rating at all (a few older accounts): let them sign up for any clinic, or make them ask?**
*Default: not gated. Status: open, asked 2026-11-05.*

**137. Can a player two levels below ask (a 2.5 for a 4.0 clinic), or only one level below?**
*Default: anyone below may ask; you decide. Status: open, asked 2026-11-05.*

**138. Players can no longer change their own rating once it is set (otherwise a 2.5 could type 3.0 and skip your approval). You change it from the Players tab on the laptop. OK?**
*Default: yes. Status: answered 2026-12-03, the other way: you asked for players to be able to change their own rating, and they can (20261204000001; decision 0048, amended). You can still change it too.*

## AE. Level approval on beginner clinics (added 2026-11-05)

Decision 0048 takes the number in a clinic's name as its minimum. Her ask of
2026-11-04 named only 2.5 for 3.0+ and 3.5 for 4.0.

**139. "Ladies Beginner - 2.5": can a player rated 2.0 sign up without asking you?**
*Default: yes, a beginner clinic is open to anyone at or below its level. Status: ANSWERED 2026-11-05: "Beginner clinics can be open to anyone up to a 3.0, I guess, even though it says beginner to 2.5" (decision 0049).*

**140. "Ladies 2.5+": does a player rated 2.0 need your OK?**
*Default: yes, the same as a 2.5 for a 3.0+. Status: ANSWERED 2026-11-05: "Yes, that is correct" (a 2.0 asks, decision 0049).*

## AF. Beginner clinics and stronger players (added 2026-11-05)

Her text of 2026-11-05 (decision 0049): *"Beginner clinics can be open to anyone up to a 3.0, I guess"*. The app no longer keeps anyone lower out; nothing keeps anyone higher out either.

**142. A player rated 3.5 or higher signs up for a beginner clinic. Should the app refuse them, or let them in and leave it to Tara to remove them?**
*Default: let them in; Tara can remove anyone from the roster. Status: open, asked 2026-11-05.*

## AG. Offers now that people move straight in (added 2026-11-05)

Her text of 2026-11-04 (decision 0047): a Waitlist player moves straight to
You're In! unless it is the same day, when they must accept. Her 10-15 email
(decision 0041) gave every offer one hour. Only same-day invitations are left
for that hour to apply to.

**141. Someone you invite on the day of the clinic has to accept. Should that invitation still run out after 1 hour, or stay open until you cancel it or the clinic starts?**
*Default: stays open, as the app does today; you can cancel it and pick someone else. Status: open, asked 2026-11-05.*

## AH. Her "Next update" list, the two that wait (added 2026-11-07)

Her notes of 2026-11-06 (decision 0051). Items 1, 2, 5 and 6 are built; these
two need her rules first.

**143. Rain halfway through: who pays half, and what about anyone already charged?**
Item 3: "Capabilities of charging 1/2 for a clinic in case it rains halfway through".
*Default: a "Rained out at half" button on a clinic charges everyone in You're In! half their price, and anyone already charged the full price gets half back. Status: ANSWERED 2026-11-07: "Nobody will be charged ahead of time, so if it were to rain halfway through the clinic, I would just be able to manually change the clinic rate. It might just be easiest if I have the option to change the clinic rate always ... if I could have the option to charge half, then that means everybody would be charged half if it were to rain". Built as decision 0053.*

**144. Adding someone who is not in the app: what do you need on the roster?**
Item 4: "Allow me capabilities of adding someone that is not in the app. I'll take care of collecting payment from them."
*Default: a first and last name only, shown on the roster and the court sheet as a guest; they get no messages and are never charged by the app. Status: ANSWERED 2026-11-07: "I just want the capability of inputting their name first and last. And then I would just take care of the payment" (decision 0052).*

## AI. Juniors and summer camp (added 2026-11-14)

From her document of 2026-11-07 (`docs/juniors/spec-2026-11-07.md`): 146 to 151
are the decisions on its last page, and 145 and 152 to 155 are ours. The plan
that depends on them is `docs/juniors/plan.md`. Phase 1 (children, programs,
Elite approvals) needs only 145 and starts without the rest.

**145. The waiver a parent signs for each child: what is the exact text?**
Spec 01: "Require a parent-signed waiver for each child". The adult waiver came from the club's form (question 45); in September she sent the tennis camp (parent/guardian) form.
*Default: that parent/guardian form, word for word, signed once per child per year like the adult one. Status: answered 2026-11-17: "Yes" (decision 0060).*

**146. School year: are weekdays bought separately (Monday and Wednesday as two purchases), or together as one package?**
Her first open decision. It sets what "Register for Session" buys and what the cap counts.
*Default: none. This blocks school-year sessions (phase 2). Status: answered 2026-11-17: "They can sign up for Monday and or Wednesday". Each weekday is its own purchase at its own price, for example Orange Dot $160 for Tuesdays, $140 for Thursdays, $300 for both (decision 0060).*

**147. School year: is there a sibling discount, and how much?**
Her second open decision. Summer is $5 off each extra sibling per day.
*Default: no school-year sibling discount until she says otherwise. Status: answered 2026-11-17: "None" (decision 0060).*

**148. Summer rainouts: what is charged for a canceled day, and for a morning that ends early?**
Her third open decision.
*Default: a canceled day is not charged; a day that ends early is charged in full unless she lowers it on her day screen (she can always charge less). Status: answered 2026-11-17: "We don't cancel for rain". She sets the price herself when a child is picked up early (decision 0060).*

**149. A full camp day, then a spot opens: how does a waiting request become a booking?**
Her fourth open decision: "avoid silently confirming a last-minute billable place".
*Default: she offers the spot, the parent gets a notification and must tap Accept before it counts or can be charged, as invitations work for adults today. Status: answered 2026-11-17: "Yes" (decision 0060).*

**150. Siblings: which child is "first" when programs cost different amounts, and how does a price she typed combine with the $5?**
Her fifth open decision.
*Default: the most expensive child pays full and each other child gets $5 off; a price she typed is final and gets no automatic discount. Status: answered 2026-11-17: only for regular campers; the most expensive child pays full, the second gets $5 off. Elite: question 168 (decision 0060).*

**151. Two parents on one child: who can book, change and cancel, and whose card pays?**
Her sixth open decision.
*Default: either parent can book and cancel; each booking is paid by the card of the parent who made it, shown on the booking. Status: answered 2026-11-17: "Yes either" (decision 0060).*

**152. When does the spring school-year session start, and when should registration open?**
Sets the real deadline for phases 1 to 3 (John's January 1 is the target).
*Default: none. We need the dates. Status: answered 2026-11-17: the winter session comes first. It starts 2027-01-04, sign-ups open 2026-12-15, end date not set: question 166 (decision 0060).*

**153. The five programs: names, descriptions, age guidance, days, times, prices (member and non-member, session and drop-in), and caps for spring.**
Her seventh open decision, the data itself. She enters it on the laptop once phase 1 is built; we need the first season's numbers to test with.
*Default: she types them in herself when the screen is ready. Status: she sends them on 2026-11-18 (2026-11-17 text).*

**154. When does summer camp registration open?**
Sets the target for phase 4.
*Default: none. We need the date. Status: answered 2026-11-17: "Let's say march 1 for summer for now" (decision 0060).*

**155. Treats: the price of one treat, and is it the same for every program?**
Spec 04 shows the treat price when a parent gives permission.
*Default: one price for every program, set by her on the laptop. Status: answered 2026-11-17: "$3/treat" (decision 0060).*

## AJ. Winter juniors (added 2026-11-17, decision 0060)

From her answers to 145 to 155.

**166. Winter session: when is the last class, and which days are off (for example Martin Luther King Day or February break)?**
*Default: none. Status: answered 2026-12-10 by John: not needed. Tara sets each session's first and last class and its days off herself on the laptop (decision 0063), and the winter sessions are published (hosted, read 2026-12-10).*

**167. Does each weekday have its own cap? For example, can Tuesdays be full while Thursdays still have room?**
*Default: yes. Each weekday has its own cap, and a child on both days counts once on each. Status: answered 2026-11-30 by John: yes, for example Red Dot takes 20 on Mondays and 20 on Wednesdays; you type each day's number (decision 0063).*

**168. Siblings in summer: if one child is a regular camper and the other is in Elite on the same day, does anyone get $5 off?**
*Default: no. The $5 applies only between two or more regular campers on the same day; Elite days are full price. Status: open.*

**169. Junior Elite and Elite: if you decline a child, may the parent ask again later?**
*Default: no. The parent sees it was declined and cannot ask again; you can still approve the child yourself at any time (decision 0061). Status: open.*

**170. Should you get a notification when a parent asks for Junior Elite or Elite approval, and the parent one when you answer?**
*Default: no notification for now; requests show in your Action Needed list on the laptop. The wording would come to John to sign off (decision 0061). Status: open for the parent's half; you are notified since 2026-12-11 (issue #203; the words are question 196).*

## AL. Winter sign-ups and drop-ins (added 2026-11-30, decision 0063)

What we chose while building winter sign-ups and drop-ins, so you can say
"yes" or change it. John decided the big parts on 2026-11-30: you charge
each sign-up yourself, a full day means drop-ins you approve, and Elite runs
day by day like the adult clinics. The group names and when a session is
charged are questions 173 and 174 (from the 2026-11-30 call); Elite is 184.

**176. Drop-ins: when can parents start asking for them? Members and non-members get the same access.**
*Default: from the non-member opening time you set for that day's session, for everyone. Status: answered 2026-12-01: "Drop ins anytime (we need to make it clear that drop ins are only when there is space. Like adults, I don't want juniors or their parents to see how many we are taking / capping at." Any time once the session is published (decision 0063, Tara's answers; 20261203000004).*

**177. If you decline a drop-in date, may the parent ask for that same date again?**
*Default: no. They can ask for other dates. Status: open.*

**178. A child has drop-ins booked on, say, Mondays, then the parent signs them up for all the Mondays. What happens to the drop-ins?**
*Default: the drop-ins still to come are canceled, since the sign-up covers them; a drop-in already played is still charged. Status: open.*

**179. "Can't Attend": until when can a parent tell you, and can they take it back?**
*Default: until the class starts, and it cannot be taken back. It never changes the price. Status: open.*

**180. Joining late: until when can a parent sign up for a session, and what do they pay?**
*Default: until the last class starts, at the full price; you lower it for that child if you want (for example after the first two weeks). Status: answered 2026-12-01: "Yes they can. I will Prorate and “set price”". The default, as built (decision 0063, Tara's answers).*

**181. A parent who does not play has no player profile of their own. Should their children get member prices if the family are FXE members?**
*Default: no. Member prices go to children whose parent's own profile is marked member, so such a parent would need you to set them up as a member player. Status: answered 2026-12-09: "Yes kids under members get member pricing" (decision 0069). Already so: every account has its own profile with the membership question, and a parent who does not play answers it too (decision 0067).*

**182. Members mark themselves member when they sign up, and you correct it on their profile. That choice now also sets their children's prices. Fine?**
*Default: yes, as today; your correction moves the children's unpaid sign-ups to the right price. Status: answered 2026-12-01: "Yes" (decision 0063, Tara's answers).*

**183. Must a parent have a card saved to sign up for a whole session, as for a drop-in?**
*Default: yes, since you charge that card. Status: answered 2026-12-01: "Correct" (decision 0063, Tara's answers).*

**184. Elite days work like the adult clinics. That means after Friday noon every child goes on the Waitlist, members' children too, and a non-member's child is never in automatically, only when you move them in. Is that what you want for Elite?**
*Default: yes, exactly as the adults. Status: open.*

**185. Juniors money and Foxcroft's share: should the board report include winter sessions and drop-ins?**
*Default: no, juniors stay out of that report until you say. Status: answered 2026-12-01: "Junior shows. Is it easy to NOT show drop ins tho on the report?" Session fees count, dated by the session's first class; drop-in fees stay off (decision 0063, Tara's answers; 20261203000004).*

**186. Notifications for juniors: what should a parent get when a sign-up goes through, and when you approve or decline a drop-in? Your words, as for the adult ones.**
*Default: no notification until you send the wording; the parent sees the status in the app. Status: answered 2026-12-01 for an approved drop-in: "We have space today at 4pm! See you then", with the class's own day and time filled in (the filled-in forms approved by John 2026-12-01). Nothing on a decline or a sign-up: she gave no words (decision 0063, Tara's answers; 20261203000004). The other two in the words John approved 2026-12-10 ("what you have sound good"): a sign-up, "Quinn is in Red Dot, Mondays at 4:00 PM, starting Jan 4."; a decline, "Quinn's drop-in on Mon Jan 11 wasn't approved." (20261210000006).*

**187. A drop-in's price: if you change a session's drop-in price after a parent has asked but before you approve, which price?**
*Default: the price the parent saw when they asked. You can still change one child's price yourself. Status: open.*

## AM. A player's place on the Waitlist (added 2026-12-03, decision 0064)

**188. When someone joins a Waitlist they'll see "You're #7 on the Waitlist", so they know 6 people are ahead of them. That also tells them how long the Waitlist is, and someone could join and leave just to look. Is that OK?**
*Default: yes, show the exact place. Status: answered 2026-12-03 (relayed by John): "yes thats okay". As built (decision 0064; `newest_joiners_place_is_the_length` in `tests/sql/waitlist_position.sql`).*

**189. If you put someone back on the Waitlist (say they declined), they keep the spot they first joined in, so everyone who joined after them moves back one. Is that right?**
*Default: yes, the order they first joined. Status: answered 2026-12-03 (relayed by John): "old spot". As built (decision 0064; `put_back_keeps_old_place` in `tests/sql/waitlist_position.sql`).*

## AO. Juniors programs by age (added 2026-12-07, decision 0065)

**190. A child sees only the programs that fit their age. Which day counts: the day they sign up, or the first class of the session? (A child turning 3 on January 2 could not sign up in December for January's Red Dot if it is the sign-up day.)**
*Default: the day they sign up, and you can always add any child yourself. Status: answered 2026-12-07 by John: "sign up counts". As built (decision 0065; `g1k_today_is_new_york` in `tests/sql/junior_ages.sql`).*

**191. A parent who does not play: should they still sign the adult waiver before using the app?**
*Default: no; they sign each child's waiver, and the adult one when they register for a clinic themselves (the app already refuses an unsigned adult's registration). Status: answered 2026-12-09: "They do not need to sign adult waiver unless they play" (decision 0069). The waiver no longer comes before the app for a parent who does not play; registering for a clinic themselves asks for it.*

**192. Elite days: if you change an Elite day's length, should its price stay what you set? (For adults the price follows the length: 60 minutes $18/$23, 90 minutes $22/$28.)**
*Default: yes, it stays what you typed; you change it with Change price. Built that way 2026-12-09 (launch checklist J8, `20261209000001`) so a length change never quietly charges the adult price. Status: answered 2026-12-09: "Allow me to set price for elite" (decision 0069). Built that way.*

**193. A parent who doesn't play hasn't signed the adult waiver. If you put them in a clinic yourself (Move In, or approving their late request), should the app stop you until they sign, or let you and remind them?**
*Default: let you, as with a full clinic: you are warned, never blocked, and they are asked to sign the next time they open the app. Status: answered 2026-12-10 by John: "let you", the default (decision 0069).*

**194. Walk-ins: when a pro adds a child who is already in the app, it shows up for you as a drop-in at the drop-in price and you charge it like any drop-in. A child not in the app goes on your Action Needed until the parent signs up; you then link it to the child and it becomes a drop-in. OK?**
*Default: yes. Status: answered 2026-12-10 by John: "yes", the default.*

**195. If you decline a child's drop-in for a day and they show up anyway, should a pro be able to add them as a walk-in, or should that stay your call?**
*Default: your call; a pro is told "Tara declined this child's drop-in today." and you can still add them yourself (20261210000005, the sql-auditor's finding). Status: open, added 2026-12-10.*

## AP. Hearing about requests (added 2026-12-11, issue #203)

**196. You now get a notification on your phone when a parent asks you to approve a child for a program, or asks for a drop-in. What should they say?**
*Default: "Maria Alvarez asked to approve Quinn for Junior Elite." and "Maria Alvarez asked to drop Quinn into Orange Dot on Mon Jan 11 and Mon Jan 18." (one notification per request, never the parent's note; 20261211000004). Status: open.*

## AR. Drop-ins without your approval (added 2026-12-13, decision 0070)

**208. You said only Elite and Junior Elite need your approval, so a Red Dot, Orange Dot or Yellow drop-in date with room is now confirmed the moment the parent taps it. Three things we decided for now; OK? (1) A full day still comes to you to approve or decline, as today. (2) If whole-session sign-ups come in after drop-ins were confirmed, the class can go over your cap that day, as when you approve past it today. (3) You can't take back a drop-in confirmed this way; you still decide whether to charge it.**
*Default: all three as described (20261213000001). (1) is hers, by text 2026-12-13: "Red does not need my approval at all. Just when it goes over cap". Status: open for (2) and (3).*

## AK. Christmas week and the pros' fees (added 2026-11-14, docs audit)

**171. Christmas week: registration for the week of Sunday 12-27 would open Thursday 12-24 at 8:00 AM (members) and Friday 12-25 at noon (everyone else). Keep those, or move them?**
*Default: keep them. Tara, 2026-12-22, by text: members at 1:30 PM that day, everyone else 8:00 AM on 12-23, "a one-time thing just because Christmas is coming". Set with Sign-up times on her laptop (docs/changelog/2026-12-22-week-sign-up-times.md). Status: answered 2026-12-22.*

**172. Your pros on a clinic's roster show as owing a fee after it. Do pros ever pay for a clinic?**
*Default: no, pros never pay; we would then take them off the list of fees to charge (today the app still lists a pro on a roster as owing, backlog). Status: open, first asked 2026-10-21.*

## AN. Juniors, from the 2026-11-30 call

Two places where the call differs from her 2026-11-07 document. Elite on the call (weekly, cap 12, like the adults) is question 184.

**173. Programs: the call named six (Red Dot, Orange Dot, Green Dot, Junior Elite, Elite, Yellow Ball Recreational) and said you will rename them. Your document has five, without Green Dot. Which names should parents see?**
*Default: the five from your document until you send the new names. Status: open.*

**174. A full session: is the card charged the moment a parent registers, or when you tap Charge, as with clinics today? On the call you said "I charge their card".**
*Default: when the parent registers, as your document says ("charge the full session amount upon confirmed registration"). Status: answered 2026-12-09: "Let me charge it. So no not automatically" (decision 0069). As built since decision 0063: her tap charges.*
## AQ. Court reservations (added 2026-11-16)

John, 2026-11-16: *"lets get court reservatiosn up asap."* Supersedes her "Correct." to question 42 once she picks a date (205). The plan is `docs/courts/plan.md`; every default below is a setting she can change later.

**197. Who can book a court: members only, or non-members too?**
*Default: members only (the member switch you already set on each player). Non-members see nothing.*

**198. Which courts can be booked, and what hours, by day of the week? Are there lights for evenings?**
*Default: courts 1 to 5, 7:00 AM to 9:00 PM every day.*

**199. How long can a booking be, and how far ahead can people book?**
*Default: 60 or 90 minutes, starting on the hour or half hour; up to 7 days ahead, opening at 7:00 AM.*

**200. Limits per person: how many bookings a day, and how many upcoming at once?**
*Default: 1 a day and 2 upcoming per account.*

**201. Is there a charge: a court fee, a guest fee, or a fee for a no-show or late cancel?**
*Default: free, no card involved.*

**202. Does the person booking name who they are playing with?**
*Default: no; an optional "Playing with" note only you can read.*

**203. Cancelling: any time before the start, or a cutoff?**
*Default: any time before it starts.*

**204. Can members see who booked a court, or only that it is taken?**
*Default: only that it is taken. You see names.*

**205. When should the club switch from reservemycourt.com, and what about bookings already made there?**
*Default: you pick the date; until then only you and the test accounts see it. Bookings already on reservemycourt.com are re-entered by you (or by the members) on the switch date.*

**206. Clinics: how many courts does each clinic use, and which ones?**
Clinics will hold their courts automatically so nobody can book over them.
*Default: one court per 4 spots counted down from court 5, plus any court you put someone on in the roster.*

**207. Junior sessions: how many courts does each one use, and which ones?** (added 2026-12-11, sql-auditor)
Junior sessions don't hold courts yet, so someone could book a court during one.
*Default: none held until you answer; members can't book courts until then anyway.*

## AS. From the 2026-12-23 audit (added 2026-12-23)

**209. The line under the membership question at sign-up is yours: "Members get 24-hour early access to all clinics". Since everyone else moved to Friday noon it is 28 hours. What should it say?**
*Default: "Members get early access to all clinics" (draft, not shown yet). Status: answered 2026-12-26, "everything in parentheses is correct": "Members get early access to all clinics" (decision 0072).*

**210. The card sentence is about clinics only, and juniors have their own. Can one line cover everything, now that you charge a junior session with your own tap?**
Today: "Your card will only be charged after a clinic you attended, a late cancellation or no-show. Cancel at least 3 hours before clinic and you will not be charged."
*Default (draft, not shown yet): "Your card is charged after a clinic, drop-in or Elite day you attended, a late cancellation or no-show. Cancel a clinic at least 3 hours before and you will not be charged. A full junior session is charged after you sign up, which can be before the first class." Status: open.*

**211. Someone deletes their account while they are in an upcoming clinic. Their spot opens and nothing tells you. Do you want a notification?**
*Default: yes, the same one you get when a player cancels. Status: answered 2026-12-26, "everything in parentheses is correct": yes (decision 0072).*

**212. A parent cancels a drop-in that was already confirmed. It leaves your roster and nothing tells you. Do you want a notification?**
*Default: yes, the same way an adult's cancel tells you. Status: answered 2026-11-07, in her juniors spec: "Approved drop-in cancels: Free any time before class starts. Update roster and notify Tara." Built with decision 0072.*

**213. "Ladies 105 has been canceled." and "A spot opened in Ladies 105." don't say which day. Someone can be in two with the same name. Add the day and time?**
*Default: yes, as on your own cancel notice since December: "Ladies 105 (Tue Jan 12, 9:00 AM) has been canceled." Status: answered 2026-12-26, "everything in parentheses is correct": yes (decision 0072).*

**214. Elite days: after sign-ups close, 3 hours before, can a parent still ask you for a late spot, as an adult can?**
*Default: no change; today the page only says "Registration has closed for this clinic." Status: answered 2026-12-26, overtaken: Elite drop-ins are asked for on the session now, until the class starts (decision 0072).*

**215. The Active switch on a player: what should turning it off do? Today an adult you switch off can still sign up for clinics.**
*Default: no change until you say. The other choice: they can't sign up or ask for a late spot, and you can still add them yourself. Status: answered 2026-12-26, "everything in parentheses is correct": leave it as it is for now (decision 0072).*

**216. A late request on a full clinic: the app refuses when you say yes, because you once said "assuming there is space". Everywhere else it asks "are you sure" and lets you. Should this ask too?**
*Default: ask, like the rest. Status: answered 2026-12-26, "everything in parentheses is correct": ask, then let her (decision 0072).*

**217. A child who came as a walk-in and never signed up: how long should the app keep the name, the parent's phone and the note?**
*Default: until the end of that season, then removed; the class count stays. Status: answered 2026-12-26, "everything in parentheses is correct": until the season ends (decision 0072).*

Three from her Elite change of 2026-12-26 (her words are in `docs/roadmap.md`).

**218. Elite: is it still kids only, or can adults sign up too? "A hybrid of adult and junior" reads both ways.**
*Default: kids only. "Hybrid" is how sign-up works: a whole session like the juniors, or one week at a time like the adults. Status: answered 2026-12-26, "everything in parentheses is correct": kids only (decision 0072).*

**219. Elite drop-ins: do you still say yes to each child's date, or are they in if there is room?**
*Default: you say yes to each, as you asked on 2026-12-13 for Elite and Junior Elite. Status: answered 2026-12-26, "everything in parentheses is correct": she approves each date (decision 0072).*

**220. Junior Elite drop-ins: stay as they are (any date, any time), or open week by week like Elite?**
*Default: stay as they are. Only Elite changes. Status: answered 2026-12-26, "everything in parentheses is correct": stays as it is (decision 0072).*

**221. Before a week's Elite drop-ins open, what should parents read there?**
*Default: "Drop-ins open Thursday at 8 AM for members and Friday at noon for everyone else." Until you say, no dates show and nothing says why. Status: answered 2026-12-26, "everything in parentheses is correct": the default, word for word (decision 0072).*

Two more, found while checking her messages of 2026-12-26.

**222. When you copy a week and you had changed a clinic's price by hand (the $15 babysitting), should the copy keep your price? Today only Elite days keep theirs; every other copy goes back to the usual price.**
*Default: keep your price. Status: answered 2026-12-26, "no need to worry about this too much": no change (decision 0072).*

**223. A Red Dot, Orange Dot or Yellow drop-in gets in by itself when there is room (question 208). Do you want a notification each time?**
*Default: no. Status: answered 2026-12-26, "everything in parentheses is correct": no (decision 0072).*

One more, found on the phone while building her answer to 221.

**224. The Elite drop-in line says "Thursday", and a parent can see it weeks before the class. On December 26, for a class on January 11, "Thursday" reads as December 31, but drop-ins open January 7. Should it say which week?**
*Default: "Drop-ins open the Thursday before each class week at 8 AM for members and that Friday at noon for everyone else." (draft, not shown). Until you say, your words from 221 stay. Status: open.*

**225. A walk-in child's name, parent's phone and note go "at the end of that season" (question 217). Your winter camps are one-day sessions, so "the end" would be that same night, before you could call the parent. Would 30 days after the last class work for everything, camps and seasons?**
*Default: yes, 30 days after the last class of the session they came to. Until you say, nothing is erased. Status: open.*
Her change of 2026-12-27 (sign up first, you answer after).

**226. Three things about it: do kids you already approved go straight in, do the Monday and Wednesday mini camps change too, and after a no does the parent read "[name]'s spot in [clinic] wasn't approved."?**
*Default: yes to all three (Alex texted her these on 2026-12-27). Built that way, decision 0073. Status: answered 2026-12-27 for the first two, "Yes to all": kids already approved go straight in, and both mini camps change too (decision 0073). The words after a no were not in that text; they stay as Alex approved them.*

Found overnight on 2026-12-27, walking the camps and the winter sessions through the app.

**227. A child comes to a camp while their sign-up still waits for your yes. Can you still approve it after the camp, so you can charge it? Today you can't once the last class ends.**
*Default: yes, for 7 days after the last class. Until you say, nothing changes. Example: a parent signs up Sunday night, you never see it, and the child plays Monday at 11. On Tuesday you say yes and charge $40. Status: open.*

**228. For a one-day camp, a parent taps "Can't Attend" before it starts. Do they still pay?**
*Default: no. Today it only marks the child away and the fee stays, as in a long session. Example: at 9 in the morning a parent taps Can't Attend for the 11:00 camp, and you do not charge the $40. Status: open.*

**229. When Elite or Junior Elite is full, should a new sign-up still come to you to say yes or no? Today the parent is told it is full and you never see it.**
*Default: yes, it still comes to you. Example: Junior Elite has 30 of 30, a new parent taps Register, and the child shows under Sign-ups to approve. Status: open.*

**230. Two siblings ask to drop in to the same Red Dot class and there is room. Do both get in right away? Today the first is in and the second waits for you.**
*Default: yes, both. Example: a 4 and a 5 year old both ask for Monday Red Dot with 6 spots left, and both are in. Status: open.*

**231. Winter prices and dates: Monday Red Dot and Monday Junior Elite are priced for 7 classes and Saturday Red Dot for 5, but the calendar shows 8 dates for each. Which days are off (January 18? February 15?), and is Monday Elite 7 classes or 8?**
*Default: none; only you know. You add the days off on the laptop. Example: with January 18 off, Monday Red Dot has 7 classes, which matches its price. Status: open.*

**232. Monday's mini camp (December 28): non-members pay $40 to sign up and $35 to drop in. Wednesday's is $40 for both. Should Monday's drop-in be $40 too?**
*Default: leave Monday as it is; nothing is charged yet. Example: a non-member's child who comes to Monday's camp without signing up pays $35, not $40. Status: open.*

**233. You can now set when a clinic's sign-up closes. When you copy a week, should the copy close at the same point before its start?**
*Default: yes. Today a copied clinic goes back to closing 3 hours before. Example: you set Tuesday's clinic to close at 6 PM on Monday, and next week's copy closes at 6 PM on Monday too. Status: open.*

### How 52 to 57 are being sent

Round two of the review page (2026-09-21, later): the Words tab now shows her
applied wording tagged "Your words", the chrome that arrived with the waiver,
deletion and Past, and only these six questions. The artifact was republished
at the same link; the same page on the admin site (`web/review.html`, page
version 2) saves as she types once it is deployed.

### How 43 to 51 were sent

Not as this file. On 2026-09-18 they went to Tara as the Questions tab of her review page (`docs/archive/tara-review/index.html`, published privately at https://claude.ai/artifact/1H3fCuvG7pkc9scTAJmfkL for Alex to share), in the plainer wording that page uses. Her answers come back as one pasted text; record them here with a date and a decision number, as 0007 and 0012 were.


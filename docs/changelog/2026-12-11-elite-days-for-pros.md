# 2026-12-11: pros see the children on an Elite day

Launch checklist J10. A child registered on a juniors clinic (an Elite day)
now shows on a pro's Today and week like an adult does: the name, the court,
the 105 rounds and Came / No-show. Decision 0061 hid children from pros
until phase 3, behind five guards that had to move together; migration
`20261211000001` moves all of them (`pro_week`, `pro_today`,
`clinic_round_people`, `clinic_rounds`, `admin_set_round_court`,
`pro_assign_court`, `require_pro_today`). A pro sees no age and no phone for
an Elite-day child; Tara has both on her roster.

Test: `pro_role` r10 now says a pro sees, seats, courts and marks the child,
and Tara sees both of the child's seats. 8 of its 10 rows were red before the
migration and green after.

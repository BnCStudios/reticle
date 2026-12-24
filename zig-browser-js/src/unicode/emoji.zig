//! The sequences of characters that are one emoji: the properties of strings that ECMA-262
//! lists for `\p{…}` with the flag `v`.
//!
//! Made from emoji-sequences.txt and emoji-zwj-sequences.txt of Unicode 17.0.0
//! (https://www.unicode.org/Public/17.0.0/emoji/). Not here is what follows from the
//! properties of characters: a Basic_Emoji of one character has Emoji_Presentation and is no
//! Regional_Indicator, and a RGI_Emoji_Modifier_Sequence is an Emoji_Modifier_Base other than
//! U+1F46A and an Emoji_Modifier.

/// What is a Basic_Emoji with U+FE0F after it, as a set like those in `properties.zig`.
pub const with_selector =
    \\a9 4 1f8d c d8 16 5a+5 f+1 17d a6 1d+2 1+1 5+2 c7 e7+1 a 9 3a+1 3+4 9 2 6 4 2 1+1 2 3 3+1 8+2 5 1 1c+1 2 1+1 1
    \\12 2 13 1+3 1 1+1 3 6 8+1 16 6 1 1 15 6+1 2 2+2 8 5+1 2+1 1 2 1 1 6 3 11+1 f 2 1b+1 3c 192+1 1cf+2 528 c 259 1
    \\1bed6+1 c+1 82 34 e9 2+8 9 46 18+1 1+2 2+1 2b+3 5+b 13 1 1 47 1 bb 4b+1 24+1 2+6 d 2+3 2 14 2 8+1 9 5+2 c+2 8+2
    \\2 1 4 6 3 6 d0 1+2 10+5 3 6 2
;

/// Come before U+FE0F U+20E3 in an Emoji_Keycap_Sequence.
pub const keycaps = "#*0123456789";

/// The letters of the RGI_Emoji_Flag_Sequence that is made of two Regional_Indicator.
pub const flags =
    \\AC AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY
    \\BZ CA CC CD CF CG CH CI CK CL CM CN CO CP CQ CR CU CV CW CX CY CZ DE DG DJ DK DM DO DZ EA EC EE EG EH ER ES ET
    \\EU FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU IC ID IE IL IM
    \\IN IO IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF
    \\MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK
    \\PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TA TC
    \\TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM UN US UY UZ VA VC VE VG VI VN VU WF WS XK YE YT ZA ZM ZW
;

/// What the tags in a RGI_Emoji_Tag_Sequence spell, between U+1F3F4 and U+E007F.
pub const tags = "gbeng gbsct gbwls";

/// RGI_Emoji_ZWJ_Sequence. A `+` is U+200D, a `*` each Emoji_Modifier and a `~` each other
/// than the one for the `*`.
pub const joined =
    \\26D3 FE0F + 1F4A5
    \\26F9 FE0F + 2640 FE0F
    \\26F9 FE0F + 2642 FE0F
    \\26F9 * + 2640 FE0F
    \\26F9 * + 2642 FE0F
    \\2764 FE0F + 1F525
    \\2764 FE0F + 1FA79
    \\1F344 + 1F7EB
    \\1F34B + 1F7E9
    \\1F3C3 + 2640 FE0F
    \\1F3C3 + 2640 FE0F + 27A1 FE0F
    \\1F3C3 + 2642 FE0F
    \\1F3C3 + 2642 FE0F + 27A1 FE0F
    \\1F3C3 + 27A1 FE0F
    \\1F3C3 * + 2640 FE0F
    \\1F3C3 * + 2640 FE0F + 27A1 FE0F
    \\1F3C3 * + 2642 FE0F
    \\1F3C3 * + 2642 FE0F + 27A1 FE0F
    \\1F3C3 * + 27A1 FE0F
    \\1F3C4 + 2640 FE0F
    \\1F3C4 + 2642 FE0F
    \\1F3C4 * + 2640 FE0F
    \\1F3C4 * + 2642 FE0F
    \\1F3CA + 2640 FE0F
    \\1F3CA + 2642 FE0F
    \\1F3CA * + 2640 FE0F
    \\1F3CA * + 2642 FE0F
    \\1F3CB FE0F + 2640 FE0F
    \\1F3CB FE0F + 2642 FE0F
    \\1F3CB * + 2640 FE0F
    \\1F3CB * + 2642 FE0F
    \\1F3CC FE0F + 2640 FE0F
    \\1F3CC FE0F + 2642 FE0F
    \\1F3CC * + 2640 FE0F
    \\1F3CC * + 2642 FE0F
    \\1F3F3 FE0F + 26A7 FE0F
    \\1F3F3 FE0F + 1F308
    \\1F3F4 + 2620 FE0F
    \\1F408 + 2B1B
    \\1F415 + 1F9BA
    \\1F426 + 2B1B
    \\1F426 + 1F525
    \\1F43B + 2744 FE0F
    \\1F441 FE0F + 1F5E8 FE0F
    \\1F468 + 2695 FE0F
    \\1F468 + 2696 FE0F
    \\1F468 + 2708 FE0F
    \\1F468 + 2764 FE0F + 1F468
    \\1F468 + 2764 FE0F + 1F48B + 1F468
    \\1F468 + 1F33E
    \\1F468 + 1F373
    \\1F468 + 1F37C
    \\1F468 + 1F393
    \\1F468 + 1F3A4
    \\1F468 + 1F3A8
    \\1F468 + 1F3EB
    \\1F468 + 1F3ED
    \\1F468 + 1F466
    \\1F468 + 1F466 + 1F466
    \\1F468 + 1F467
    \\1F468 + 1F467 + 1F466
    \\1F468 + 1F467 + 1F467
    \\1F468 + 1F468 + 1F466
    \\1F468 + 1F468 + 1F466 + 1F466
    \\1F468 + 1F468 + 1F467
    \\1F468 + 1F468 + 1F467 + 1F466
    \\1F468 + 1F468 + 1F467 + 1F467
    \\1F468 + 1F469 + 1F466
    \\1F468 + 1F469 + 1F466 + 1F466
    \\1F468 + 1F469 + 1F467
    \\1F468 + 1F469 + 1F467 + 1F466
    \\1F468 + 1F469 + 1F467 + 1F467
    \\1F468 + 1F4BB
    \\1F468 + 1F4BC
    \\1F468 + 1F527
    \\1F468 + 1F52C
    \\1F468 + 1F680
    \\1F468 + 1F692
    \\1F468 + 1F9AF
    \\1F468 + 1F9AF + 27A1 FE0F
    \\1F468 + 1F9B0
    \\1F468 + 1F9B1
    \\1F468 + 1F9B2
    \\1F468 + 1F9B3
    \\1F468 + 1F9BC
    \\1F468 + 1F9BC + 27A1 FE0F
    \\1F468 + 1F9BD
    \\1F468 + 1F9BD + 27A1 FE0F
    \\1F468 * + 2695 FE0F
    \\1F468 * + 2696 FE0F
    \\1F468 * + 2708 FE0F
    \\1F468 * + 2764 FE0F + 1F468 *
    \\1F468 * + 2764 FE0F + 1F48B + 1F468 *
    \\1F468 * + 1F33E
    \\1F468 * + 1F373
    \\1F468 * + 1F37C
    \\1F468 * + 1F393
    \\1F468 * + 1F3A4
    \\1F468 * + 1F3A8
    \\1F468 * + 1F3EB
    \\1F468 * + 1F3ED
    \\1F468 * + 1F430 + 1F468 ~
    \\1F468 * + 1F4BB
    \\1F468 * + 1F4BC
    \\1F468 * + 1F527
    \\1F468 * + 1F52C
    \\1F468 * + 1F680
    \\1F468 * + 1F692
    \\1F468 * + 1F91D + 1F468 ~
    \\1F468 * + 1F9AF
    \\1F468 * + 1F9AF + 27A1 FE0F
    \\1F468 * + 1F9B0
    \\1F468 * + 1F9B1
    \\1F468 * + 1F9B2
    \\1F468 * + 1F9B3
    \\1F468 * + 1F9BC
    \\1F468 * + 1F9BC + 27A1 FE0F
    \\1F468 * + 1F9BD
    \\1F468 * + 1F9BD + 27A1 FE0F
    \\1F468 * + 1FAEF + 1F468 ~
    \\1F469 + 2695 FE0F
    \\1F469 + 2696 FE0F
    \\1F469 + 2708 FE0F
    \\1F469 + 2764 FE0F + 1F468
    \\1F469 + 2764 FE0F + 1F469
    \\1F469 + 2764 FE0F + 1F48B + 1F468
    \\1F469 + 2764 FE0F + 1F48B + 1F469
    \\1F469 + 1F33E
    \\1F469 + 1F373
    \\1F469 + 1F37C
    \\1F469 + 1F393
    \\1F469 + 1F3A4
    \\1F469 + 1F3A8
    \\1F469 + 1F3EB
    \\1F469 + 1F3ED
    \\1F469 + 1F466
    \\1F469 + 1F466 + 1F466
    \\1F469 + 1F467
    \\1F469 + 1F467 + 1F466
    \\1F469 + 1F467 + 1F467
    \\1F469 + 1F469 + 1F466
    \\1F469 + 1F469 + 1F466 + 1F466
    \\1F469 + 1F469 + 1F467
    \\1F469 + 1F469 + 1F467 + 1F466
    \\1F469 + 1F469 + 1F467 + 1F467
    \\1F469 + 1F4BB
    \\1F469 + 1F4BC
    \\1F469 + 1F527
    \\1F469 + 1F52C
    \\1F469 + 1F680
    \\1F469 + 1F692
    \\1F469 + 1F9AF
    \\1F469 + 1F9AF + 27A1 FE0F
    \\1F469 + 1F9B0
    \\1F469 + 1F9B1
    \\1F469 + 1F9B2
    \\1F469 + 1F9B3
    \\1F469 + 1F9BC
    \\1F469 + 1F9BC + 27A1 FE0F
    \\1F469 + 1F9BD
    \\1F469 + 1F9BD + 27A1 FE0F
    \\1F469 * + 2695 FE0F
    \\1F469 * + 2696 FE0F
    \\1F469 * + 2708 FE0F
    \\1F469 * + 2764 FE0F + 1F468 *
    \\1F469 * + 2764 FE0F + 1F469 *
    \\1F469 * + 2764 FE0F + 1F48B + 1F468 *
    \\1F469 * + 2764 FE0F + 1F48B + 1F469 *
    \\1F469 * + 1F33E
    \\1F469 * + 1F373
    \\1F469 * + 1F37C
    \\1F469 * + 1F393
    \\1F469 * + 1F3A4
    \\1F469 * + 1F3A8
    \\1F469 * + 1F3EB
    \\1F469 * + 1F3ED
    \\1F469 * + 1F430 + 1F469 ~
    \\1F469 * + 1F4BB
    \\1F469 * + 1F4BC
    \\1F469 * + 1F527
    \\1F469 * + 1F52C
    \\1F469 * + 1F680
    \\1F469 * + 1F692
    \\1F469 * + 1F91D + 1F468 ~
    \\1F469 * + 1F91D + 1F469 ~
    \\1F469 * + 1F9AF
    \\1F469 * + 1F9AF + 27A1 FE0F
    \\1F469 * + 1F9B0
    \\1F469 * + 1F9B1
    \\1F469 * + 1F9B2
    \\1F469 * + 1F9B3
    \\1F469 * + 1F9BC
    \\1F469 * + 1F9BC + 27A1 FE0F
    \\1F469 * + 1F9BD
    \\1F469 * + 1F9BD + 27A1 FE0F
    \\1F469 * + 1FAEF + 1F469 ~
    \\1F46E + 2640 FE0F
    \\1F46E + 2642 FE0F
    \\1F46E * + 2640 FE0F
    \\1F46E * + 2642 FE0F
    \\1F46F + 2640 FE0F
    \\1F46F + 2642 FE0F
    \\1F46F * + 2640 FE0F
    \\1F46F * + 2642 FE0F
    \\1F470 + 2640 FE0F
    \\1F470 + 2642 FE0F
    \\1F470 * + 2640 FE0F
    \\1F470 * + 2642 FE0F
    \\1F471 + 2640 FE0F
    \\1F471 + 2642 FE0F
    \\1F471 * + 2640 FE0F
    \\1F471 * + 2642 FE0F
    \\1F473 + 2640 FE0F
    \\1F473 + 2642 FE0F
    \\1F473 * + 2640 FE0F
    \\1F473 * + 2642 FE0F
    \\1F477 + 2640 FE0F
    \\1F477 + 2642 FE0F
    \\1F477 * + 2640 FE0F
    \\1F477 * + 2642 FE0F
    \\1F481 + 2640 FE0F
    \\1F481 + 2642 FE0F
    \\1F481 * + 2640 FE0F
    \\1F481 * + 2642 FE0F
    \\1F482 + 2640 FE0F
    \\1F482 + 2642 FE0F
    \\1F482 * + 2640 FE0F
    \\1F482 * + 2642 FE0F
    \\1F486 + 2640 FE0F
    \\1F486 + 2642 FE0F
    \\1F486 * + 2640 FE0F
    \\1F486 * + 2642 FE0F
    \\1F487 + 2640 FE0F
    \\1F487 + 2642 FE0F
    \\1F487 * + 2640 FE0F
    \\1F487 * + 2642 FE0F
    \\1F575 FE0F + 2640 FE0F
    \\1F575 FE0F + 2642 FE0F
    \\1F575 * + 2640 FE0F
    \\1F575 * + 2642 FE0F
    \\1F62E + 1F4A8
    \\1F635 + 1F4AB
    \\1F636 + 1F32B FE0F
    \\1F642 + 2194 FE0F
    \\1F642 + 2195 FE0F
    \\1F645 + 2640 FE0F
    \\1F645 + 2642 FE0F
    \\1F645 * + 2640 FE0F
    \\1F645 * + 2642 FE0F
    \\1F646 + 2640 FE0F
    \\1F646 + 2642 FE0F
    \\1F646 * + 2640 FE0F
    \\1F646 * + 2642 FE0F
    \\1F647 + 2640 FE0F
    \\1F647 + 2642 FE0F
    \\1F647 * + 2640 FE0F
    \\1F647 * + 2642 FE0F
    \\1F64B + 2640 FE0F
    \\1F64B + 2642 FE0F
    \\1F64B * + 2640 FE0F
    \\1F64B * + 2642 FE0F
    \\1F64D + 2640 FE0F
    \\1F64D + 2642 FE0F
    \\1F64D * + 2640 FE0F
    \\1F64D * + 2642 FE0F
    \\1F64E + 2640 FE0F
    \\1F64E + 2642 FE0F
    \\1F64E * + 2640 FE0F
    \\1F64E * + 2642 FE0F
    \\1F6A3 + 2640 FE0F
    \\1F6A3 + 2642 FE0F
    \\1F6A3 * + 2640 FE0F
    \\1F6A3 * + 2642 FE0F
    \\1F6B4 + 2640 FE0F
    \\1F6B4 + 2642 FE0F
    \\1F6B4 * + 2640 FE0F
    \\1F6B4 * + 2642 FE0F
    \\1F6B5 + 2640 FE0F
    \\1F6B5 + 2642 FE0F
    \\1F6B5 * + 2640 FE0F
    \\1F6B5 * + 2642 FE0F
    \\1F6B6 + 2640 FE0F
    \\1F6B6 + 2640 FE0F + 27A1 FE0F
    \\1F6B6 + 2642 FE0F
    \\1F6B6 + 2642 FE0F + 27A1 FE0F
    \\1F6B6 + 27A1 FE0F
    \\1F6B6 * + 2640 FE0F
    \\1F6B6 * + 2640 FE0F + 27A1 FE0F
    \\1F6B6 * + 2642 FE0F
    \\1F6B6 * + 2642 FE0F + 27A1 FE0F
    \\1F6B6 * + 27A1 FE0F
    \\1F926 + 2640 FE0F
    \\1F926 + 2642 FE0F
    \\1F926 * + 2640 FE0F
    \\1F926 * + 2642 FE0F
    \\1F935 + 2640 FE0F
    \\1F935 + 2642 FE0F
    \\1F935 * + 2640 FE0F
    \\1F935 * + 2642 FE0F
    \\1F937 + 2640 FE0F
    \\1F937 + 2642 FE0F
    \\1F937 * + 2640 FE0F
    \\1F937 * + 2642 FE0F
    \\1F938 + 2640 FE0F
    \\1F938 + 2642 FE0F
    \\1F938 * + 2640 FE0F
    \\1F938 * + 2642 FE0F
    \\1F939 + 2640 FE0F
    \\1F939 + 2642 FE0F
    \\1F939 * + 2640 FE0F
    \\1F939 * + 2642 FE0F
    \\1F93C + 2640 FE0F
    \\1F93C + 2642 FE0F
    \\1F93C * + 2640 FE0F
    \\1F93C * + 2642 FE0F
    \\1F93D + 2640 FE0F
    \\1F93D + 2642 FE0F
    \\1F93D * + 2640 FE0F
    \\1F93D * + 2642 FE0F
    \\1F93E + 2640 FE0F
    \\1F93E + 2642 FE0F
    \\1F93E * + 2640 FE0F
    \\1F93E * + 2642 FE0F
    \\1F9B8 + 2640 FE0F
    \\1F9B8 + 2642 FE0F
    \\1F9B8 * + 2640 FE0F
    \\1F9B8 * + 2642 FE0F
    \\1F9B9 + 2640 FE0F
    \\1F9B9 + 2642 FE0F
    \\1F9B9 * + 2640 FE0F
    \\1F9B9 * + 2642 FE0F
    \\1F9CD + 2640 FE0F
    \\1F9CD + 2642 FE0F
    \\1F9CD * + 2640 FE0F
    \\1F9CD * + 2642 FE0F
    \\1F9CE + 2640 FE0F
    \\1F9CE + 2640 FE0F + 27A1 FE0F
    \\1F9CE + 2642 FE0F
    \\1F9CE + 2642 FE0F + 27A1 FE0F
    \\1F9CE + 27A1 FE0F
    \\1F9CE * + 2640 FE0F
    \\1F9CE * + 2640 FE0F + 27A1 FE0F
    \\1F9CE * + 2642 FE0F
    \\1F9CE * + 2642 FE0F + 27A1 FE0F
    \\1F9CE * + 27A1 FE0F
    \\1F9CF + 2640 FE0F
    \\1F9CF + 2642 FE0F
    \\1F9CF * + 2640 FE0F
    \\1F9CF * + 2642 FE0F
    \\1F9D1 + 2695 FE0F
    \\1F9D1 + 2696 FE0F
    \\1F9D1 + 2708 FE0F
    \\1F9D1 + 1F33E
    \\1F9D1 + 1F373
    \\1F9D1 + 1F37C
    \\1F9D1 + 1F384
    \\1F9D1 + 1F393
    \\1F9D1 + 1F3A4
    \\1F9D1 + 1F3A8
    \\1F9D1 + 1F3EB
    \\1F9D1 + 1F3ED
    \\1F9D1 + 1F4BB
    \\1F9D1 + 1F4BC
    \\1F9D1 + 1F527
    \\1F9D1 + 1F52C
    \\1F9D1 + 1F680
    \\1F9D1 + 1F692
    \\1F9D1 + 1F91D + 1F9D1
    \\1F9D1 + 1F9AF
    \\1F9D1 + 1F9AF + 27A1 FE0F
    \\1F9D1 + 1F9B0
    \\1F9D1 + 1F9B1
    \\1F9D1 + 1F9B2
    \\1F9D1 + 1F9B3
    \\1F9D1 + 1F9BC
    \\1F9D1 + 1F9BC + 27A1 FE0F
    \\1F9D1 + 1F9BD
    \\1F9D1 + 1F9BD + 27A1 FE0F
    \\1F9D1 + 1F9D1 + 1F9D2
    \\1F9D1 + 1F9D1 + 1F9D2 + 1F9D2
    \\1F9D1 + 1F9D2
    \\1F9D1 + 1F9D2 + 1F9D2
    \\1F9D1 + 1FA70
    \\1F9D1 * + 2695 FE0F
    \\1F9D1 * + 2696 FE0F
    \\1F9D1 * + 2708 FE0F
    \\1F9D1 * + 2764 FE0F + 1F48B + 1F9D1 ~
    \\1F9D1 * + 2764 FE0F + 1F9D1 ~
    \\1F9D1 * + 1F33E
    \\1F9D1 * + 1F373
    \\1F9D1 * + 1F37C
    \\1F9D1 * + 1F384
    \\1F9D1 * + 1F393
    \\1F9D1 * + 1F3A4
    \\1F9D1 * + 1F3A8
    \\1F9D1 * + 1F3EB
    \\1F9D1 * + 1F3ED
    \\1F9D1 * + 1F430 + 1F9D1 ~
    \\1F9D1 * + 1F4BB
    \\1F9D1 * + 1F4BC
    \\1F9D1 * + 1F527
    \\1F9D1 * + 1F52C
    \\1F9D1 * + 1F680
    \\1F9D1 * + 1F692
    \\1F9D1 * + 1F91D + 1F9D1 *
    \\1F9D1 * + 1F9AF
    \\1F9D1 * + 1F9AF + 27A1 FE0F
    \\1F9D1 * + 1F9B0
    \\1F9D1 * + 1F9B1
    \\1F9D1 * + 1F9B2
    \\1F9D1 * + 1F9B3
    \\1F9D1 * + 1F9BC
    \\1F9D1 * + 1F9BC + 27A1 FE0F
    \\1F9D1 * + 1F9BD
    \\1F9D1 * + 1F9BD + 27A1 FE0F
    \\1F9D1 * + 1FA70
    \\1F9D1 * + 1FAEF + 1F9D1 ~
    \\1F9D4 + 2640 FE0F
    \\1F9D4 + 2642 FE0F
    \\1F9D4 * + 2640 FE0F
    \\1F9D4 * + 2642 FE0F
    \\1F9D6 + 2640 FE0F
    \\1F9D6 + 2642 FE0F
    \\1F9D6 * + 2640 FE0F
    \\1F9D6 * + 2642 FE0F
    \\1F9D7 + 2640 FE0F
    \\1F9D7 + 2642 FE0F
    \\1F9D7 * + 2640 FE0F
    \\1F9D7 * + 2642 FE0F
    \\1F9D8 + 2640 FE0F
    \\1F9D8 + 2642 FE0F
    \\1F9D8 * + 2640 FE0F
    \\1F9D8 * + 2642 FE0F
    \\1F9D9 + 2640 FE0F
    \\1F9D9 + 2642 FE0F
    \\1F9D9 * + 2640 FE0F
    \\1F9D9 * + 2642 FE0F
    \\1F9DA + 2640 FE0F
    \\1F9DA + 2642 FE0F
    \\1F9DA * + 2640 FE0F
    \\1F9DA * + 2642 FE0F
    \\1F9DB + 2640 FE0F
    \\1F9DB + 2642 FE0F
    \\1F9DB * + 2640 FE0F
    \\1F9DB * + 2642 FE0F
    \\1F9DC + 2640 FE0F
    \\1F9DC + 2642 FE0F
    \\1F9DC * + 2640 FE0F
    \\1F9DC * + 2642 FE0F
    \\1F9DD + 2640 FE0F
    \\1F9DD + 2642 FE0F
    \\1F9DD * + 2640 FE0F
    \\1F9DD * + 2642 FE0F
    \\1F9DE + 2640 FE0F
    \\1F9DE + 2642 FE0F
    \\1F9DF + 2640 FE0F
    \\1F9DF + 2642 FE0F
    \\1FAF1 * + 1FAF2 ~
;

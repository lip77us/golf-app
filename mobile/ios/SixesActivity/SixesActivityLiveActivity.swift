//
//  SixesActivityLiveActivity.swift
//  SixesActivity
//
//  The Sixes lock screen — five slots, one view, every state
//  (docs/design-review/handoff-sixes-lock/SPEC.md).
//
//  **Build one view; the states are data.** There is no draw state, no waiting
//  card and no "open to draw" button: the pairing changes, the two names change,
//  the pip advances. A push announces it; the activity is already correct.
//
//  **Read-only, deliberately.** No buttons anywhere. Every action in Sixes is
//  group state that wants the app's confirmation, and a lock-screen button on
//  group state strands the other three golfers.
//

import ActivityKit
import SwiftUI
import WidgetKit

struct SixesActivityLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SixesActivityAttributes.self) { context in
            LockScreenView(state: context.state, isStale: context.isStale)
                // Faded rather than hidden.  A board nobody has scored on in
                // an hour is still true about the last hole played — it just
                // should not look as live as one that moved a minute ago.
                .opacity(context.isStale ? 0.55 : 1)
                .activityBackgroundTint(Sixes.deepPine.opacity(0.92))
                .activitySystemActionForegroundColor(Sixes.mint)

        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(s.number.text)
                        .font(Sixes.display(26, .bold))
                        .foregroundStyle(Sixes.side(s.number.colour))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(s.state.word).font(Sixes.display(15, .semibold))
                        Text(s.state.toPlay)
                            .font(Sixes.body(9, .bold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text("\(s.header.game) · \(s.header.segment)")
                        .font(Sixes.body(9, .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if s.kind == "survivor" {
                            SurvivorSidesView(sides: s.sides)
                        } else if s.kind == "triple_cup" {
                            // Keep it in step with the lock card. The Nassau
                            // expanded island drifted from its own once.
                            CupSidesView(sides: s.sides)
                        } else {
                            SidesView(sides: s.sides)
                        }
                        if let needle = s.needle {
                            CupNeedleView(needle: needle)
                        } else if s.kind == "triple_cup" {
                            CupCellsView(cells: s.pips)
                        } else {
                            PipsView(pips: s.pips)
                        }
                        // Expanded has no locked footer competing for the row,
                        // so the strip and the rows — the shape of the round
                        // on the cards that have one — get drawn here at the
                        // size the lock screen gives them.
                        StripView(strip: s.strip)
                        if s.kind == "points", let rows = s.rows {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(rows.enumerated()),
                                        id: \.offset) { _, row in
                                    PointsRowView(row: row)
                                }
                            }
                        }
                        // **The track lives here**, not on the lock screen.
                        // Expanded has no locked footer competing for the row,
                        // so it gets 11pt cells — larger than it ever had on
                        // the card it was cut from.
                        if let track = s.track, !track.isEmpty {
                            TrackView(rows: track, ruler: s.ruler ?? [],
                                      cellHeight: 11)
                        }
                    }
                }
            } compactLeading: {
                HalvedMark(size: 13)
            } compactTrailing: {
                // What people actually see all round, beside the clock.
                if s.kind == "annandale_friday", s.number.text.isEmpty {
                    AnnandaleCompactView(strip: s.strip ?? [])
                } else {
                Text(s.number.text)
                    .font(Sixes.display(13, .bold))
                    .foregroundStyle(Sixes.side(s.number.colour))
                }
            } minimal: {
                Image(systemName: "circle.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Sixes.mint)
            }
        }
    }
}

// MARK: - The lock screen

private struct LockScreenView: View {
    /// The cards this build can draw
    /// (docs/design-review/handoff-live-activities/SPEC.md).
    /// `match` (singles + fourball) is deliberately absent from the branches
    /// below: it IS the shared composition — header, one number in the leading
    /// side's colour, both sides named, the match word, footer — so it draws
    /// with `BoardView` rather than a layout of its own. Singles and fourball
    /// differ only in how many names sit on a side, which the server has
    /// already joined with an ampersand.
    /// Sequoya 3s draws with `BoardView` too, for the same reason: three
    /// rows, both pairs named, the match word, a footer. What is different
    /// about it — the pairing rotating every third hole, the press riding in
    /// the footer beside the stake — the SERVER has already resolved into the
    /// same five slots, so there is no layout of its own to add.
    ///
    /// The five added with this build — `stableford`, `stroke_play`, `points`,
    /// `wolf`, `triple_cup` — are what lets the server stop gating them. That
    /// order is not optional: a kind leaves the server's `UNSHIPPED_KINDS` in
    /// the commit that bumps the build carrying its layout, never before, or
    /// the first phone without this build draws `UnsupportedView` on a game it
    /// was told it could start.
    static let known: Set<String> = ["sixes", "rabbit", "nassau", "skins",
                                     "match", "survivor", "sequoya", "banker",
                                     "stableford", "stroke_play", "points",
                                     "wolf", "triple_cup", "vegas",
                                     "triple_nassau",
                                     // Three TEAM Nassaus on one card of five
                                     // or six: Triple Nassau's board with a
                                     // two-line label per column.
                                     "annandale_friday",
                                     // Scramble, Shamble, Better Ball and
                                     // Irish Rumble — four games, one card.
                                     "foursome",
                                     // Multi-Group Skins: holes closing out
                                     // across a field — the shared board
                                     // layout with a winner's name as the
                                     // headline.
                                     "multi_skins",
                                     // Following: one card for every golfer
                                     // you follow — rows, or a summary at
                                     // four or more.
                                     "following"]

    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        Group {
            // A card this build does not know how to draw.  Sixes shipped
            // before `kind` existed, so absent means Sixes; anything else
            // named is a layout added after this app was installed, and
            // drawing it as a Sixes board would put one game's numbers under
            // another game's labels.
            if let kind = state.kind, !Self.known.contains(kind) {
                UnsupportedView(header: state.header)
            } else if let final = state.final {
                FinalView(header: state.header, final: final,
                          footer: state.footer)
            } else if state.kind == "rabbit" {
                RabbitBoardView(state: state, isStale: isStale)
            } else if state.kind == "nassau", let rows = state.rows {
                NassauBoardView(state: state, rows: rows, isStale: isStale)
            } else if state.kind == "skins" {
                SkinsBoardView(state: state, isStale: isStale)
            } else if state.kind == "survivor" {
                SurvivorBoardView(state: state, isStale: isStale)
            } else if state.kind == "points", let rows = state.rows {
                PointsBoardView(state: state, rows: rows, isStale: isStale)
            } else if state.kind == "triple_cup" {
                TripleCupBoardView(state: state, isStale: isStale)
            } else if state.kind == "vegas" {
                VegasBoardView(state: state, isStale: isStale)
            } else if state.kind == "triple_nassau"
                        || state.kind == "annandale_friday" {
                TripleNassauBoardView(state: state, isStale: isStale)
            } else if state.kind == "foursome" {
                FoursomeBoardView(state: state, isStale: isStale)
            } else if state.kind == "following" {
                FollowingBoardView(state: state, isStale: isStale)
            } else {
                BoardView(state: state, isStale: isStale)
            }
        }
        // **12, not 13** — the slot budget's figure
        // (`handoff-foursome-formats/HANDOFF.md` §6), taken across the set
        // rather than on one card, because the budget is the shared spec and a
        // card with its own padding is a card that has to be measured on its
        // own. It is mechanical and cuts nothing: 2pt back, on every card.
        //
        // Worth recording what it does NOT buy. The ruling costs the cup card
        // at 147 against a 136 budget and calls the gap 11pt of padding and
        // rhythm; the rhythm here was already 9, with 6 inside the headline
        // block, which is exactly what the budget allows. So the only
        // deviation was this 1pt a side, and the remaining ~9pt is in the
        // audit rather than in the layout. Measure on a device before trusting
        // the headroom.
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// The neutral scoreboard — 95% of the round, and identical on all four phones
/// bar the money line.
private struct BoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    /// **36 unless the card has something better to spend the height on.**
    ///
    /// Wolf drops to 21 because its headline is the PRICE of one hole and the
    /// four totals below it are the standing — a 36px price over a strip of
    /// 18px totals says the hole outranks the round. Every other card here
    /// headlines the figure the game is scored on, and keeps the size.
    ///
    /// Points makes the same call for a different reason and Triple Cup takes
    /// 32; both draw through their own views, so their sizes live there.
    static func headline(_ kind: String?) -> CGFloat {
        kind == "wolf" ? 21 : 36
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // The ribbon belongs to the shared frame, so it hangs off the
            // payload rather than off the kind: Survivor was simply the first
            // card to send one, and Sequoya 3s — where the stroke falls by
            // full course stroke index and can land in the one bet still live
            // — is the second. Cards that never send it are untouched: the row
            // is not drawn at all when the string is absent or empty, so it
            // costs them not even the stack's spacing.
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon,
                             tone: state.kind == "banker" ? "blue" : "gold")
            }
            HeaderView(header: state.header)
            WhoRow(who: state.who)

            // The headline and the state share ONE baseline, and the
            // sides line runs the FULL width beneath both — not inside a
            // left-hand column with the state stacked beside it. The state
            // slot is the shorter element in that row, and hanging it off the
            // top of a 36px numeral left it floating against nothing.
            //
            // The sides line paid for the change: boxed into a column it was
            // competing with the state for width, which is what forces four
            // surnames to shrink on the card that has four of them.
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .lastTextBaseline, spacing: 11) {
                    // The number wears the LEADING side's colour so the tie
                    // between the score and the side is carried by colour
                    // rather than by reading order.
                    Text(state.number.text)
                        .font(Sixes.display(Self.headline(state.kind), .bold))
                        .tracking(-1)
                        .foregroundStyle(Sixes.side(state.number.colour))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 8)
                    StateView(state: state.state)
                }
                SidesView(sides: state.sides)
            }

            PipsView(pips: state.pips)
            StripView(strip: state.strip)
            TeeRow(tee: state.tee)
            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// The reader, named — a micro label above the headline.
///
/// **Only on the cards that report a PERSON.** Stableford, Stroke Play and
/// Points headline the reader's own number, and a phone handed round a cart
/// otherwise breaks the assumption that the card is about whoever is holding
/// it. Every card that names two sides sends nothing here and spends no
/// height on it — Survivor's fitted card deleted this row on purpose, 19pt
/// spent telling a man his own name on his own lock screen.
private struct WhoRow: View {
    let who: String?

    var body: some View {
        if let who, !who.isEmpty {
            Text(who.uppercased())
                .font(Sixes.body(9.5, .bold))
                .tracking(0.5)
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(1)
        }
    }
}

/// The four-across strip: a golfer per column, and what places him.
///
/// **Four names go across, not down.** Four stacked rows of place / name /
/// score / thru measured 201pt against the 160 ceiling — clipped on device —
/// and the same four figures cost 62pt like this. Wolf established the shape;
/// Stableford's foursome and Stroke Play's flight proved it retroactively, and
/// it is now the set's answer to any four-name card.
///
/// Three cards share it, which is why it is here rather than in any of them.
private struct StripView: View {
    let strip: [SixesActivityAttributes.ContentState.StripCol]?

    var body: some View {
        if let strip, !strip.isEmpty {
            HStack(alignment: .top, spacing: 7) {
                ForEach(Array(strip.enumerated()), id: \.offset) { _, c in
                    StripColumn(col: c)
                }
            }
        }
    }
}

private struct StripColumn: View {
    let col: SixesActivityAttributes.ContentState.StripCol

    /// Mint for a claimed label (Wolf's own seat), otherwise a dim eyebrow.
    /// The reader's label is brighter than the rest without being mint —
    /// mint means *leads* on these cards and must not come to mean two things.
    private var labelColour: Color {
        (col.isLeader ?? false) ? Sixes.mint
            : .white.opacity((col.isReader ?? false) ? 0.70 : 0.42)
    }

    private var figureColour: Color {
        if (col.isLeader ?? false) || (col.isReader ?? false) { return Sixes.mint }
        return .white.opacity(0.72)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The label slot is always spent, even when empty: the columns are
            // read across, and one starting a row higher than its neighbours
            // makes the figures stop lining up.
            Text(col.label)
                .font(Sixes.body(8.5, .bold))
                .tracking(0.6)
                .foregroundStyle(labelColour)
                .lineLimit(1)
                .frame(height: 11, alignment: .leading)
            Text(col.name)
                .font(Sixes.body(10.5, .bold))
                .foregroundStyle(.white.opacity((col.isReader ?? false) ? 1 : 0.62))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(col.figure)
                .font(Sixes.display(18, .bold))
                .tracking(-0.5)
                .foregroundStyle(figureColour)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let note = col.note, !note.isEmpty {
                Text(note)
                    .font(Sixes.body(9))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }
            // The side rule. Under the number, carrying no type, so it
            // survives the always-on pull — and grey is an honest state, not a
            // missing one: before a call, three of these men are about to be
            // on a side and none of them knows which.
            Rectangle()
                .fill(col.rule == nil
                        ? .white.opacity(0.14)
                        : Sixes.side(col.rule!))
                .frame(height: 2)
                .padding(.top, 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// `TEE · WHITE` — the combo golfer's tee for the hole in front of him.
///
/// **Below a rule rather than beside the status.** Status and strokes are
/// about the bet; the tee is about the next shot, and putting it on the status
/// row would invite reading it as part of the match. The rule is what says
/// they are different subjects.
///
/// Drawn only when the server sends one, which it does only for a golfer on a
/// combo — so on every other card and for every other reader this costs
/// nothing, not even the stack's spacing.
private struct TeeRow: View {
    let tee: String?

    var body: some View {
        if let tee, !tee.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Rectangle()
                    .fill(.white.opacity(0.12))
                    .frame(height: 0.5)
                HStack(spacing: 6) {
                    Text("TEE")
                        .font(Sixes.body(9, .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.white.opacity(0.45))
                    // A neutral outline, not a green status pill: green is the
                    // app's voice for something happening TO you — strokes,
                    // bets, doubles — and a tee box is a fact about the hole.
                    Text(tee.uppercased())
                        .font(Sixes.body(10.5, .semibold))
                        .tracking(0.4)
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4,
                                             style: .continuous)
                                .stroke(.white.opacity(0.28), lineWidth: 0.5)
                        )
                    Spacer(minLength: 0)
                }
            }
        }
    }
}




/// Survivor — the headline is a WORD
/// (docs/design-review/handoff-survivor-zombie/README.md, screen 3).
///
/// Every other card opens with a value, because every other game is measured
/// in something: holes, points, skins, dollars. Survivor is measured in
/// whether you are still in it, and that is a word — `ALIVE`, `OUT`, `ZOMBIE`,
/// `BACK IN`. A count of survivors is a GROUP fact and sits in the state slot.
///
/// The strongest case for an activity in the app: you can be knocked out by a
/// shot you did not see. Elimination is a NET comparison, so watching a man
/// hole out does not tell you whether it was you.
private struct SurvivorBoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        // The FITTED card — four rows, no track
        // (docs/design-review/handoff-survivor-160pt/README.md).
        //
        // Design measured the built cards rather than estimating, and the
        // finding that decided this layout is worth keeping in front of
        // whoever edits it next: **shrinking the headline word recovers zero
        // height.** The word sits in a row with the state slot, the state slot
        // is 34pt, and the taller item sets the row. Three builds went on
        // taking the word 36 -> 26 -> 22 for height it never bought.
        //
        // The height came from deleting the `who` row (19pt spent telling a
        // man his own name on his own lock screen) and moving the track to the
        // expanded island, where it gets BIGGER cells than it had here.
        //
        // Measured: 135pt running, 153pt with the ribbon, against a ~160 cap.
        VStack(alignment: .leading, spacing: 0) {
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon)
                    .padding(.bottom, 9)
            }

            HeaderView(header: state.header)
                .padding(.bottom, 9)

            HStack(alignment: .bottom, spacing: 11) {
                // 36. Back to the design's size, and it costs nothing: the
                // state slot beside it already sets this row's height.
                Text(state.number.text)
                    .font(Sixes.display(36, .bold))
                    .tracking(-1)
                    .foregroundStyle(Sixes.side(state.number.colour))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                StateView(state: state.state,
                          colour: Sixes.side(state.number.colour))
            }

            SurvivorSidesView(sides: state.sides)
                .padding(.top, 8)

            TeeRow(tee: state.tee)
                .padding(.top, 8)

            SurvivorFooterView(footer: state.footer, thru: state.thru,
                               isStale: isStale)
                .padding(.top, 9)
        }
    }
}

/// The fitted card's sides row — ONE line, not two.
///
/// `Nobody out yet · Paul, Dave, Sam`: the lead phrase carries the state at
/// full weight, the group sits behind it dimmed. The old card spent a row on
/// each and a `who` row above them naming the reader; all three collapse to
/// this, which is most of what got the card under the ceiling.
private struct SurvivorSidesView: View {
    let sides: [SixesActivityAttributes.ContentState.Side]

    var body: some View {
        let lead  = sides.first
        let group = sides.count > 1 ? sides[1].names : ""
        return HStack(spacing: 5) {
            if let lead, !lead.names.isEmpty {
                Text(lead.names)
                    .font(Sixes.body(12.5, .bold))
                    .foregroundStyle(Sixes.side(lead.colour).opacity(
                        lead.colour == "neutral" ? 0.9 : 1))
            }
            if !group.isEmpty {
                Text("·")
                    .font(Sixes.body(12.5))
                    .foregroundStyle(.white.opacity(0.35))
                Text(group)
                    .font(Sixes.body(12.5))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
    }
}

/// A headline whose digits each wear their own team's colour.
///
/// `2–1` entirely in orange says *orange leads*. It does not say which digit
/// is his, and the golfer has to hold a convention to work it out. Split, it
/// is strictly more information in the same pixels — whose each number is, and
/// still who leads, more plainly than before because the larger number now
/// wears the leader's colour on its own (`RULINGS-team-cup-lock.md` §4).
///
/// **It falls back to the plain string whenever `parts` is absent**, which is
/// every card but the cup and every payload written before this build.
private struct SplitNumber: View {
    let number: SixesActivityAttributes.ContentState.Number
    var size: CGFloat = 32
    var tracking: CGFloat = -1

    var body: some View {
        Group {
            if let parts = number.parts, !parts.isEmpty {
                // One concatenated Text, not an HStack: the digits and the
                // dash have to sit on one baseline with the font's own
                // kerning between them, and a stack would space them itself.
                parts.reduce(Text("")) { acc, part in
                    acc + Text(part.text).foregroundColor(Sixes.side(part.colour))
                }
            } else {
                Text(number.text).foregroundColor(Sixes.side(number.colour))
            }
        }
        .font(Sixes.display(size, .bold))
        .tracking(tracking)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// `POPPING ON HOLE 13`. Gold is used nowhere else in the system, which is what
/// stops the band being read as a state.
///
/// **Except on the Banker card**, where gold is already spoken for: it marks
/// the role, and a card where gold means both *banker* and *you are popping*
/// has spent its one loud colour twice. That card's band is blue — a stroke is
/// a fact of the hole rather than an alarm. The tone comes off the card's kind
/// rather than a payload field because the rule belongs to the card, not to
/// the hole it is describing.
private struct StrokeRibbon: View {
    let text: String
    var tone: String = "gold"
    /// **Solid means a stroke of YOURS is in play**; a gold outline means the
    /// strokes are in your group and none of them is his. One hue, two fills,
    /// and the case that is not about him is the quieter row — he knows which
    /// it is without reading a name.
    ///
    /// Defaults to true, which is right for every card still sending the
    /// personal band: that one only appears when it IS about him.
    var filled: Bool = true

    private var fill: [Color] {
        tone == "blue"
            ? [Color(hex: 0xBBD9F7), Color(hex: 0x94C0EE)]
            : [Color(hex: 0xE9C063), Color(hex: 0xD9A63F)]
    }

    private var ink: Color {
        filled ? Color(hex: tone == "blue" ? 0x0C2438 : 0x3A2703)
               : Color(hex: tone == "blue" ? 0xBBD9F7 : 0xE9C063)
    }

    var body: some View {
        // Drawn INSIDE the content, not bled over the card's edge.
        //
        // The first version chased the design's edge-to-edge band with negative
        // padding: `.padding(.horizontal, 15)` then `-15` cancelled out, and
        // `.padding(.top, -13)` lifted the whole band above the card's content
        // area — where the lock screen's container clips. The server was
        // sending POPPING ON HOLE 8 and nothing appeared on the phone.
        //
        // Escaping a clipping parent needs the shared LockScreenView's padding
        // restructured, which every card would feel. A gold band that is
        // visible beats a perfectly specified one that is not; the bleed can
        // come back with that refactor.
        // **Drawn at the height of its own label** — 12pt, no vertical
        // padding (`handoff-foursome-formats/HANDOFF.md` §5). It was a 22pt
        // padded capsule, which with the 9pt rhythm above it cost 31pt: more
        // than the whole headroom under the 160pt ceiling, and the reason the
        // band could not go on the cup card at all. At label height it is 21
        // with its rhythm, and the card lands inside.
        Text(text)
            .font(Sixes.body(10, .bold))
            .tracking(0.9)
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 12, alignment: .leading)
            .padding(.horizontal, 7)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(filled
                          ? AnyShapeStyle(LinearGradient(
                                colors: fill,
                                // **Left to right, not top to bottom.** At
                                // twelve points a vertical gradient is two
                                // bands of colour in six pixels each; across
                                // the card it reads as one piece of gold.
                                startPoint: .leading, endPoint: .trailing))
                          : AnyShapeStyle(Color.clear))
            )
            .overlay(
                // Unfilled is thinner ink by definition, so this is the one
                // value here a drawing cannot settle — check it on a device
                // under always-on (~74% dim) before the cup.
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(filled ? Color.clear : ink, lineWidth: 1)
            )
    }
}

/// The Survivor being played — a row per golfer, a cell per hole.
///
/// Scoped to one Survivor rather than the round: on a lock screen the only
/// Survivor that can still cost you money is the one you are in, and a
/// round-length track is the leaderboard's job.
///
/// The reader's row is marked by the brighter NAME, not by a colour — the
/// accent belongs to the headline.
private struct TrackView: View {
    let rows: [SixesActivityAttributes.ContentState.TrackRow]
    let ruler: [Int]
    /// 11 in the expanded island, which has the room. The lock-screen card no
    /// longer draws a track at all.
    var cellHeight: CGFloat = 11

    /// A return is WHITE, not mint. Mint is the reader's colour on this card,
    /// and a return lands on whichever row it happened to — mint would mean
    /// his good fortune on one row and his opponent's on the next. White says
    /// *the round turned here* and leaves who it turned for to the row.
    private func fill(_ cell: String) -> Color {
        switch cell {
        case "now":   return .white.opacity(0.34)
        case "out":   return Sixes.orange
        case "zom":   return Sixes.plum
        case "back":  return .white
        case "gone", "fut", "zplay": return .clear
        default:      return .white.opacity(0.17)
        }
    }

    private func stroke(_ cell: String) -> Color {
        switch cell {
        case "now":   return .white.opacity(0.55)
        case "fut":   return .white.opacity(0.12)
        case "zplay": return Sixes.plum
        case "back":  return .white.opacity(0.9)
        default:      return .clear
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !ruler.isEmpty {
                HStack(spacing: 3) {
                    Text("").frame(width: 34)
                    ForEach(ruler, id: \.self) { h in
                        Text("\(h)")
                            .font(Sixes.body(9.5, .bold))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            ForEach(rows, id: \.label) { row in
                HStack(spacing: 3) {
                    Text(row.label)
                        .font(Sixes.body(9.5, .bold))
                        .foregroundStyle(.white.opacity(row.isReader ? 0.95 : 0.55))
                        .lineLimit(1)
                        .frame(width: 34, alignment: .leading)
                    ForEach(Array(row.cells.enumerated()), id: \.offset) { _, cell in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(fill(cell))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(stroke(cell), lineWidth: 1)
                            )
                            .frame(height: 11)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

/// Stake terms and money left, the locked corner right.
///
/// The fade is on the stake terms ONLY — nesting the money inside it would
/// multiply the opacity and dim the one figure that is the reader's own.
private struct SurvivorFooterView: View {
    let footer: SixesActivityAttributes.ContentState.Footer
    var thru: String? = nil
    var isStale: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Text(isStale ? "No scores in a while" : footer.context)
                .font(Sixes.body(11))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
            if !footer.money.isEmpty {
                Text(footer.money)
                    .font(Sixes.body(11, .semibold))
                    .foregroundStyle(.white)
            }
            Spacer(minLength: 8)
            if let thru, !thru.isEmpty {
                // Locked: never wraps, never yields to anything on its left.
                Text(thru)
                    .font(Sixes.body(11, .semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// Skins — one number, nobody named
/// (docs/design-review/handoff-live-activities/skins-HANDOFF.md).
///
/// The one card that puts money in the headline, and the packet is explicit
/// that no other may: everyone on the tee is playing for the same pot, so it is
/// not personal and does not break the neutral board. The footer's money IS
/// personal, which is why this is also the only card in the family with a
/// divider — the two figures are different money and should not read as one
/// column.
///
/// The sides slot stays empty of names. In skins the field is the opponent, and
/// naming it would be a list — the thing a lock screen has least room for. What
/// sits there is where the pot came from, which is the reason the number is big.
private struct SkinsBoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // The stroke band is the shared FRAME's, not one game's — see
            // BoardView. It hangs off the payload rather than the kind, so a
            // card whose server has not started sending one is untouched: the
            // row is not drawn at all, costing it not even the stack's
            // spacing.
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon)
            }
            HeaderView(header: state.header)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(state.number.text)
                        .font(Sixes.display(36, .bold))
                        .tracking(-1)
                        .foregroundStyle(Sixes.side(state.number.colour))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if let story = state.sides.first {
                        Text(story.names)
                            .font(Sixes.body(11.5))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                Spacer(minLength: 0)
                StateView(state: state.state)
            }

            Rectangle()
                .fill(.white.opacity(0.11))
                .frame(height: 0.5)
            TeeRow(tee: state.tee)
            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// Nassau — two matches, two equal rows, no 36px number anywhere
/// (docs/design-review/handoff-live-activities/nassau-HANDOFF.md).
///
/// The second row is paid for by the sides moving up. Sixes restated both
/// pairings on every update because the pairing changed every match; Nassau's
/// are fixed at setup, so naming them once buys the space — and a number can
/// wear its side's colour without the reader ever re-learning which is which.
private struct NassauBoardView: View {
    let state: SixesActivityAttributes.ContentState
    let rows: [SixesActivityAttributes.ContentState.Row]
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // The stroke band is the shared FRAME's, not one game's — see
            // BoardView. It hangs off the payload rather than the kind, so a
            // card whose server has not started sending one is untouched: the
            // row is not drawn at all, costing it not even the stack's
            // spacing.
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon)
            }
            HeaderView(header: state.header)
            NamedOnceView(sides: state.sides)
            ForEach(rows, id: \.label) { MatchRowView(row: $0) }
            TeeRow(tee: state.tee)
            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// Both sides on one line, named once. The longest string this design has to
/// hold — four surnames in the 2v2 variant — so it shrinks rather than wraps.
private struct NamedOnceView: View {
    let sides: [SixesActivityAttributes.ContentState.Side]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(sides.enumerated()), id: \.offset) { i, side in
                if i > 0 {
                    Text("v.")
                        .font(Sixes.body(11))
                        .foregroundStyle(.white.opacity(0.40))
                }
                Circle()
                    .fill(Sixes.side(side.colour))
                    .frame(width: 5, height: 5)
                Text(side.names)
                    .font(Sixes.body(12.5, .semibold))
                    .foregroundStyle(.white.opacity(0.88))
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.62)
    }
}

/// One match: label, number in the leading side's colour, its press chip, and
/// the state on the right.
private struct MatchRowView: View {
    let row: SixesActivityAttributes.ContentState.Row

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.label)
                .font(Sixes.body(9.5, .bold))
                .tracking(0.5)
                .foregroundStyle(.white.opacity(0.52))
                .frame(width: 52, alignment: .leading)

            Text(row.text)
                .font(Sixes.display(25, .bold))
                .tracking(-0.6)
                .foregroundStyle(Sixes.side(row.colour))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if let bottom = row.bottom {
                let c = Sixes.side(row.bottomColour ?? "neutral")
                Text(bottom)
                    .font(Sixes.body(8.5, .bold))
                    .foregroundStyle(c)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(c.opacity(0.20), in: Capsule())
            }

            if let chip = row.chip {
                Text(chip)
                    .font(Sixes.body(8.5, .bold))
                    .foregroundStyle(Sixes.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Sixes.orange.opacity(0.20),
                                in: Capsule())
            }

            Spacer(minLength: 4)

            Text(row.note)
                .font(Sixes.body(9, .bold))
                .tracking(0.4)
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}

/// Points 5-3-1 — three rows, and they are the card
/// (`handoff-lock-screens/personal/HANDOFF.md`).
///
/// **Three rows is one more than any other card carries, and it is affordable
/// for the reason the format is: Points is three-handed only.** No partner to
/// name, no side to colour, and the row count can never grow. The nine points
/// are divided rather than earned, so a point you took is a point neither of
/// the others got — a single number cannot describe that state, which is why
/// the rows survived the height audit and the headline did not.
///
/// **The headline gave way, not the rows.** 36px became 21 because the
/// reader's own total already sits three lines below at full weight, so the
/// big number was the only slot on the card repeating something. That is the
/// opposite call to Survivor, where the 36px word was protected — the
/// difference is duplication, not importance.
private struct PointsBoardView: View {
    let state: SixesActivityAttributes.ContentState
    let rows: [SixesActivityAttributes.ContentState.Row]
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon, tone: "gold")
            }
            HeaderView(header: state.header)
            WhoRow(who: state.who)

            HStack(alignment: .lastTextBaseline, spacing: 9) {
                // 21 while the rows are the live thing — the headline was
                // duplicating the reader's own row, so it gave way rather
                // than the rows. On the closing card it holds MONEY, which
                // duplicates nothing, so it takes some of the size back. Not
                // all of it: the three rows are still there.
                Text(state.number.text)
                    .font(Sixes.display((state.closed ?? false) ? 26 : 21, .bold))
                    .tracking(-0.5)
                    .foregroundStyle(Sixes.side(state.number.colour))
                    .lineLimit(1)
                Spacer(minLength: 8)
                StateView(state: state.state)
            }

            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    PointsRowView(row: row)
                }
            }

            TeeRow(tee: state.tee)
            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// `Sam Reid  43  5` — the golfer, his total, and what he just won.
///
/// **Two different marks, and they mean two different things.** The row at
/// full weight is the READER; mint on the total is the LEADER. They are
/// usually different men, and a card that used one mark for both would be
/// unreadable in the state that matters most.
///
/// On a watcher's card nothing is bold at all — the tell that none of it is
/// about him. That falls out for free: no row says it is his.
private struct PointsRowView: View {
    let row: SixesActivityAttributes.ContentState.Row

    private var mine: Bool { row.isReader ?? false }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.label)
                .font(Sixes.body(12, mine ? .bold : .regular))
                .foregroundStyle(.white.opacity(mine ? 1 : 0.62))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text(row.text)
                .font(Sixes.display(12, .bold))
                .monospacedDigit()
                .foregroundStyle(row.colour == "mint"
                                 ? Sixes.mint
                                 : .white.opacity(mine ? 1 : 0.62))
            // The last hole's award. **It sets its own alpha rather than
            // inheriting the row's** — a dimmed row multiplying a dimmed
            // numeral put losing awards near 30% white, illegible at 10.5px
            // and worse under always-on. A fixed width so three single digits
            // form a column rather than three ragged right edges.
            //
            // Mint marks the BEST award on the hole, never the leader: a man
            // who scrambled a 3 while somebody else took the 5 reads dim,
            // which is the column's whole job.
            Text(row.award ?? "")
                .font(Sixes.body(10.5, .bold))
                .monospacedDigit()
                .foregroundStyle((row.awardBest ?? false) ? Sixes.mint
                                               : .white.opacity(0.62))
                .frame(width: 26, alignment: .trailing)
        }
    }
}

/// Triple Cup — the headline is the CUP SCORE, including `0–0`
/// (`handoff-lock-screens/triple-cup/HANDOFF.md`).
///
/// Triple Cup exists to produce a cup score, and the match in front of you is
/// a way of earning one point in it. Those are different questions, and the
/// smaller slot takes the second one. An earlier design pass swapped them for
/// the Fourball to avoid headlining `0–0` and it was wrong: **a headline that
/// means one thing before the first point and another after is a slot nobody
/// can learn.**
///
/// 32px rather than 36 — the headline here is two numbers and a dash, and it
/// is the widest string any card in the set puts in that slot.
///
/// The sides line is ONE row, always. Holes 13–18 run two Singles at once, and
/// a row each measured 163pt — over the 160 ceiling on its own, before the
/// cells. Surnames buy both matches for nothing.
private struct TripleCupBoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon, tone: "gold",
                             filled: state.filled ?? true)
            }
            HeaderView(header: state.header)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .lastTextBaseline, spacing: 11) {
                    // Never mint. Mint is the app's colour, not a side's, and
                    // this number belongs to whichever side is ahead — or to
                    // neither, which is what `neutral` draws. With `parts` it
                    // belongs to BOTH, one digit each, which is more than the
                    // single colour could say.
                    SplitNumber(number: state.number)
                    Spacer(minLength: 8)
                    StateView(state: state.state,
                              colour: state.state.colour.map(Sixes.side))
                }
                CupSidesView(sides: state.sides)
            }

            // **Four cells or one needle, never both.** Which one is the
            // difference between the two games this card serves, and the
            // server sends exactly the one that applies.
            if let needle = state.needle, needle.blue + needle.orange > 0 {
                CupNeedleView(needle: needle)
            } else if !state.pips.isEmpty {
                CupCellsView(cells: state.pips)
            }
            TeeRow(tee: state.tee)
            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// Triple Nassau — three golfers, three matches, and never the word `DOWN`
/// (`handoff-triple-nassau-lock/HANDOFF.md`).
///
/// **The card exists for one confusion: a golfer knows he is two up, and
/// cannot remember two up on whom.** Two-player Nassau never has that problem
/// — one opponent, so a bare number is unambiguous. Here a bare number is
/// worthless, and the whole design problem is attaching each score to its
/// match inside the ceiling. It lands at 122pt.
///
/// An earlier pass drew the full six-figure grid — three matches across, two
/// bets down. It FIT, at 148pt, and it was unreadable: *a table of numbers on
/// a phone held at a tee box is a thing you resolve to look at later.* So the
/// card carries one figure per match and the header names which bet they are
/// all on, which works only because the three matches share a clock.
///
/// Colour is what lets it never say `DN`, and that is not a style choice: in
/// `MORAN·REID` there is no reader for a direction word to be relative to.
private struct TripleNassauBoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon, tone: "gold")
            }
            HeaderView(header: state.header)

            // The headline exists only on the closing card. While the round
            // is running the strip IS the content, and a single figure above
            // three matches would be the bare number this card abolishes.
            if !state.number.text.isEmpty {
                HStack(alignment: .lastTextBaseline, spacing: 11) {
                    Text(state.number.text)
                        .font(Sixes.display(32, .bold))
                        .tracking(-1)
                        .foregroundStyle(Sixes.side(state.number.colour))
                    Spacer(minLength: 8)
                    StateView(state: state.state)
                }
            }

            if let strip = state.strip, !strip.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(strip.enumerated()), id: \.offset) { _, c in
                        MatchColumn(col: c,
                                    chipColour: state.kind == "annandale_friday"
                                        ? Sixes.pressAmber : Sixes.orange)
                    }
                }
            }

            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// One match: two dots, the pairing, the figure, the rule.
///
/// The third column — the two other men playing each other — is **held back,
/// never dropped.** It has to be on the card because Triple Nassau settles
/// three ways and the question after the round is not *did I win* but **who
/// owes whom**: a golfer four up on Moran wants to know whether Moran is also
/// losing to Reid.
///
/// **The label does not dim with the figure.** 9.5pt at 68% is a floor, not a
/// preference — an earlier design had it at 8pt/38%, which measured 3.04:1 and
/// went invisible under `brightness(.74)`, leaving a reader able to see a
/// score with no way to know whose match it was.
private struct MatchColumn: View {
    let col: SixesActivityAttributes.ContentState.StripCol
    /// Orange on Triple Nassau; amber on Annandale Friday, where mint and
    /// clay are team colours and an orange chip would read as one.
    var chipColour: Color = Sixes.orange

    private var figureColour: Color {
        // Empty means ALL SQ — white, because it belongs to neither man.
        guard let c = col.colour, !c.isEmpty else { return .white.opacity(0.80) }
        // A settled match goes QUIET, not away: white at 50%, and the rule
        // goes grey rather than keeping the winner's colour. Removing the
        // column would leave a gap the reader has to interpret, and the roster
        // of three is the one thing on this card that never changes.
        if c == "dim" { return .white.opacity(0.50) }
        return Sixes.side(c).opacity((col.dim ?? false) ? 0.62 : 1)
    }

    private var labelOpacity: Double { (col.dim ?? false) ? 0.68 : 0.78 }

    /// One team, one line — Annandale Friday's head. The second line sits at
    /// .55 of the first: it names who the match is AGAINST, which is read
    /// after the line that says whose it is.
    private func teamLine(_ text: String, dot: String?, fade: Double) -> some View {
        HStack(spacing: 3.5) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Sixes.side(dot ?? "dim"))
                .frame(width: 5, height: 5)
            Text(text)
                .font(Sixes.body(9.5, .bold))
                .tracking(0.2)
                .foregroundStyle(.white.opacity(labelOpacity * fade))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(height: 12, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let second = col.label2, !second.isEmpty {
                // Same two-line slot in every column, so the figures line up.
                teamLine(col.label, dot: col.dots?.first, fade: 1)
                teamLine(second, dot: (col.dots ?? []).dropFirst().first,
                         fade: 0.55 / 0.78)
            } else {
            HStack(spacing: 3.5) {
                ForEach(Array((col.dots ?? []).enumerated()), id: \.offset) {
                    _, dot in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Sixes.side(dot))
                        .frame(width: 5, height: 5)
                }
                Text(col.label)
                    .font(Sixes.body(9.5, .bold))
                    .tracking(0.2)
                    .foregroundStyle(.white.opacity(labelOpacity))
                    .lineLimit(1)
                    // The label truncates and the figure never does.
                    .truncationMode(.tail)
            }
            .frame(height: 12, alignment: .leading)
            }

            HStack(alignment: .top, spacing: 1) {
                Text(col.figure)
                    .font(Sixes.display((col.dim ?? false) ? 17 : 23, .bold))
                    .tracking(-0.7)
                    .foregroundStyle(figureColour)
                    .lineLimit(1)
                    .fixedSize()
                // A press lands on a FIGURE, not on a row — which is the
                // difference between *somebody pressed* and *Moran pressed
                // the back nine against you*.
                if let chip = col.chip, !chip.isEmpty {
                    Text(chip)
                        .font(Sixes.body(8.5, .bold))
                        .foregroundStyle(chipColour)
                        .baselineOffset(8)
                }
            }
            .padding(.top, 2)

            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill((col.rule ?? "").isEmpty
                        ? .white.opacity(0.16)
                        : Sixes.side(col.rule!).opacity((col.dim ?? false) ? 0.45 : 1))
                .frame(height: 2)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Annandale Friday in the compact island: **the reader's matches only** —
/// two figures with six golfers, three for the pair with five — split by a
/// hairline, a press as an amber `+N`, level as `AS` to save width.
private struct AnnandaleCompactView: View {
    let strip: [SixesActivityAttributes.ContentState.StripCol]

    var body: some View {
        let mine = strip.filter { $0.isReader ?? false }
        HStack(spacing: 4) {
            ForEach(Array(mine.enumerated()), id: \.offset) { i, c in
                if i > 0 {
                    Rectangle().fill(.white.opacity(0.25))
                        .frame(width: 0.5, height: 10)
                }
                HStack(alignment: .top, spacing: 1) {
                    Text(c.figure == "ALL SQ" ? "AS" : c.figure)
                        .font(Sixes.display(13, .bold))
                        .foregroundStyle(
                            (c.colour ?? "").isEmpty || c.colour == "dim"
                                ? .white.opacity(0.8) : Sixes.side(c.colour!))
                    if let chip = c.chip, !chip.isEmpty {
                        Text(chip)
                            .font(Sixes.body(7, .bold))
                            .foregroundStyle(Sixes.pressAmber)
                    }
                }
            }
        }
    }
}

/// Las Vegas — two fixed pairs, and a number a golfer cannot work out in his
/// head (`handoff-las-vegas-lock/HANDOFF.md`).
///
/// Each hole a side's two net scores become digits, low as the tens: a 4 and a
/// 5 is `45`. The lower number wins and the DIFFERENCE is the points. 45
/// against 57 is twelve points at a quarter a point; a birdie against a bad
/// hole is ninety. **This card carries arithmetic, not news**, which puts it
/// with Stableford rather than with Sixes.
///
/// **The headline is SIGNED, which is a departure from every other match
/// card.** Those headline a neutral margin and name both sides to fix the
/// perspective problem — four golfers read the same string and the pairing
/// changes at the turn. Vegas has no such problem: the sides are fixed at
/// setup and never change, so a signed figure that agrees with the money two
/// rows below is worth more than a neutral one that does not.
///
/// The same fact is why **the reader's own side is blue on his own phone**,
/// assigned per reader rather than per team record. On a card whose headline
/// is signed, two golfers in one group seeing the same hole in opposite
/// colours is not a cosmetic difference.
///
/// At 129pt this is the clearest card in the set, and what leaves the room is
/// **the sides line doing two jobs in 18pt.**
private struct VegasBoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon, tone: "gold")
            }
            HeaderView(header: state.header)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .lastTextBaseline, spacing: 11) {
                    Text(state.number.text)
                        .font(Sixes.display(32, .bold))
                        .tracking(-1)
                        .monospacedDigit()
                        .foregroundStyle(Sixes.side(state.number.colour))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    StateView(state: state.state,
                              colour: state.state.colour.map(Sixes.side))
                }
                VegasSidesView(sides: state.sides)
            }

            TeeRow(tee: state.tee)
            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// `● Kelly & Moran 45   ● Reid & Naylor 57`.
///
/// **Names shrink, numbers never do.** If the row runs long the names take the
/// truncation and the figures stay `fixedSize` — a truncated name is
/// survivable and a truncated number is not. Same rule the Skins header
/// arrived at from the other direction.
///
/// The winning side sits at full opacity and the other at 62%, and **that
/// opacity difference is the only thing marking who won the hole**, so it has
/// to survive the always-on reduction. It also replaces the *who took that
/// one* sentence — two numbers and a weight difference say it without words,
/// the same call the Points card makes with its award column.
private struct VegasSidesView: View {
    let sides: [SixesActivityAttributes.ContentState.Side]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            ForEach(Array(sides.enumerated()), id: \.offset) { _, side in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if !side.colour.isEmpty {
                        Circle()
                            .fill(Sixes.side(side.colour))
                            .frame(width: 5, height: 5)
                    }
                    Text(side.names)
                        .font(Sixes.body(12.5, .semibold))
                        .foregroundStyle(.white.opacity(side.leading
                                                        ? 1 : 0.62))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    // The number as it was, struck through, before the number
                    // it became — so a flip is visible rather than asserted.
                    if let was = side.was, !was.isEmpty {
                        Text(was)
                            .font(Sixes.body(12, .semibold))
                            .monospacedDigit()
                            .strikethrough(true, color: .white.opacity(0.40))
                            .foregroundStyle(.white.opacity(0.40))
                            .fixedSize()
                    }
                    if let figure = side.figure, !figure.isEmpty {
                        Text(figure)
                            .font(Sixes.display(15, .bold))
                            .monospacedDigit()
                            .foregroundStyle(Sixes.side(side.colour)
                                             .opacity(side.leading ? 1 : 0.72))
                            .fixedSize()
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// The sides line — entries ACROSS, never down.
///
/// **This is where the card's height comes from.** Holes 13–18 run two
/// Singles at once, and a row each measured 163pt against a 160 ceiling —
/// over on its own, before the strip. Surnames and a dim qualifier put both
/// matches on one line for nothing.
///
/// It is the set's other sides renderer for a reason: `SidesView` stacks,
/// because Sixes and Match restate two pairings that are each long enough to
/// own a row. Here the entries are short by construction and the row count is
/// the constraint, so the axis flips.
private struct CupSidesView: View {
    let sides: [SixesActivityAttributes.ContentState.Side]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ForEach(Array(sides.enumerated()), id: \.offset) { _, side in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // Unlike the personal three, this line HAS sides — yours
                    // and theirs — so every entry carries a dot.
                    if !side.colour.isEmpty {
                        Circle()
                            .fill(Sixes.side(side.colour))
                            .frame(width: 5, height: 5)
                    }
                    Text(side.names)
                        .font(Sixes.body(12.5, side.leading ? .bold : .regular))
                        .foregroundStyle(side.leading
                                         ? Sixes.side(side.colour)
                                         : .white.opacity(0.62))
                    // **The sub-total, split the same way as the headline.**
                    // `2–0` in one colour has the identical defect one row
                    // down: monochrome, so it does not say which figure is the
                    // reader's group. One rule, both rows (RULINGS §4).
                    //
                    // When `sub` is present the qualifier MUST come from
                    // `noteShort`, not `note` — `note` still carries the whole
                    // string for a build that cannot split it, and drawing
                    // both would print the score twice.
                    if let sub = side.sub, !sub.parts.isEmpty {
                        sub.parts.reduce(Text("")) { acc, part in
                            acc + Text(part.text)
                                .foregroundColor(Sixes.side(part.colour))
                        }
                        .font(Sixes.body(12.5, .bold))
                        if let tail = side.noteShort, !tail.isEmpty {
                            Text(tail)
                                .font(Sixes.body(12.5, .semibold))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    } else if let note = side.note, !note.isEmpty {
                        // The standing, at 55% beside a name at full weight.
                        // That difference is what lets one line carry two
                        // matches and still read as two things rather than one
                        // long string.
                        Text(note)
                            .font(Sixes.body(12.5, .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
}

/// The team cup's needle — the same 7pt strip, without the cells.
///
/// Blue fills from the left, orange from the right, and **the grey between
/// them is genuinely what is still out**: both widths are shares of the
/// points AVAILABLE, not of points scored. Normalised to points played the
/// grey would vanish at the turn and the tick would stop meaning 12½, which
/// is the only thing on the card that answers *is it gone*.
///
/// Discrete cells are dropped here because a six-group cup has twenty-four
/// points, and twenty-four cells across 320 points would be decoration. The
/// casual cup keeps them because four points in a fixed order is its format.
private struct CupNeedleView: View {
    let needle: SixesActivityAttributes.ContentState.Needle

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.17))
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Sixes.blue)
                        .frame(width: geo.size.width * max(0, min(1, needle.blue)))
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(Sixes.orange)
                        .frame(width: geo.size.width * max(0, min(1, needle.orange)))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 7)
        .overlay(alignment: .center) {
            // The same tick as the cells, and it means the same thing: cross
            // it to win the cup, land on it and the cup is halved.
            Rectangle()
                .fill(.white.opacity(0.85))
                .frame(width: 2, height: 15)
                .cornerRadius(1)
        }
    }
}

/// The four points of the cup, and the line that wins it.
///
/// **Four cells are the FORMAT, not a guess.** Fourball, Foursomes and two
/// Singles, in that order, every time — which is exactly why this card can
/// carry a structure graphic where Sixes could not: a Sixes round has no fixed
/// number of matches, so three bars would have been wrong as often as right.
///
/// The tick at the centre is the half. Two of four halves the cup and 2½ wins
/// it, so the line is where the reader's eye goes to answer *is it gone* — a
/// question the four cells alone cannot answer without counting.
private struct CupCellsView: View {
    let cells: [String]

    var body: some View {
        if !cells.isEmpty {
            HStack(spacing: 5) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                    CupCell(cell: cell)
                }
            }
            .overlay(alignment: .center) {
                Rectangle()
                    .fill(.white.opacity(0.85))
                    .frame(width: 2, height: 15)
                    .cornerRadius(1)
            }
        }
    }
}

private struct CupCell: View {
    let cell: String

    var body: some View {
        Group {
            // A halved point is **both colours, split down the middle** — not
            // the white a halved segment wears elsewhere in the set. Here the
            // half is a point each rather than a point nobody took, and the
            // cell has to show two men getting paid.
            if cell == "halved" {
                LinearGradient(
                    stops: [.init(color: Sixes.blue, location: 0.5),
                            .init(color: Sixes.orange, location: 0.5)],
                    startPoint: .leading, endPoint: .trailing)
            } else if cell == "bh" {
                // Half a point to blue: the LEFT half of its next cell.
                // Blue fills from the left and orange from the right, so the
                // grey left over is exactly what is still to play.
                LinearGradient(
                    stops: [.init(color: Sixes.blue, location: 0.5),
                            .init(color: Sixes.pip("out"), location: 0.5)],
                    startPoint: .leading, endPoint: .trailing)
            } else if cell == "oh" {
                LinearGradient(
                    stops: [.init(color: Sixes.pip("out"), location: 0.5),
                            .init(color: Sixes.orange, location: 0.5)],
                    startPoint: .leading, endPoint: .trailing)
            } else {
                Sixes.pip(cell)
            }
        }
        .frame(height: 7)
        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
    }
}

/// Rabbit — one holder, no sides, and a number that is a lead rather than a
/// score (docs/design-review/handoff-live-activities/rabbit-HANDOFF.md).
///
/// The run strip is deliberately absent here. It is the only place the shape of
/// the round is drawn, and there is no room for it on the lock card — so it
/// lives in the expanded Dynamic Island and the state slot carries the holes
/// instead.
private struct RabbitBoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // The stroke band is the shared FRAME's, not one game's — see
            // BoardView. It hangs off the payload rather than the kind, so a
            // card whose server has not started sending one is untouched: the
            // row is not drawn at all, costing it not even the stack's
            // spacing.
            if let ribbon = state.ribbon, !ribbon.isEmpty {
                StrokeRibbon(text: ribbon)
            }
            HeaderView(header: state.header)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(state.number.text)
                        // A word in a number's slot: matching the digits' size
                        // makes LOOSE shout, and it is the quietest state on
                        // the card.
                        .font(Sixes.display(state.number.isWord ? 31 : 36,
                                            .bold))
                        .tracking(-1)
                        .foregroundStyle(Sixes.side(state.number.colour))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    HolderView(lines: state.sides)
                }
                Spacer(minLength: 0)
                StateView(state: state.state)
            }

            TeeRow(tee: state.tee)
            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// The holder on one line and the chasers on the next — or, when nobody holds
/// it, all three dim on one line. There is no leader to name then, and putting
/// somebody first would imply one.
private struct HolderView: View {
    let lines: [SixesActivityAttributes.ContentState.Side]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(lines, id: \.names) { line in
                HStack(spacing: 5) {
                    if line.leading {
                        Circle()
                            .fill(Sixes.side(line.colour))
                            .frame(width: 5, height: 5)
                    }
                    Text(line.names)
                        .font(Sixes.body(12.5, line.leading ? .bold : .regular))
                        .foregroundStyle(Sixes.side(line.colour))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
    }
}

/// The Halved mark — the H whose right leg is a flagstick planted in the cup.
///
/// Drawn rather than shipped as an image. At 12pt a raster of the full logo is
/// mush, a vector stays crisp at any size, and this way the two brand colours
/// come from the same tokens as the rest of the card instead of being baked
/// into a PNG that would drift the next time the palette moves.
///
/// Geometry is lifted straight from `mobile/assets/icon/halved_mark.svg` and
/// normalised against its own bounding box (x 288…956, y 210…880), so the two
/// stay in step: change the SVG and these numbers are what to update.
private struct HalvedMark: View {
    var size: CGFloat = 12

    private static let ox: CGFloat = 288
    private static let oy: CGFloat = 210
    private static let span: CGFloat = 670

    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: (x - Self.ox) / Self.span * size,
                y: (y - Self.oy) / Self.span * size)
    }

    private func rect(_ x: CGFloat, _ y: CGFloat,
                      _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(origin: pt(x, y),
               size: CGSize(width:  w / Self.span * size,
                            height: h / Self.span * size))
    }

    var body: some View {
        Canvas { ctx, _ in
            // The cup first, so the flagstick reads as standing in it.
            ctx.fill(Path(ellipseIn: rect(582, 796, 240, 84)),
                     with: .color(Sixes.mint))

            var h = Path()
            h.addRect(rect(288, 262, 118, 600))   // thick left leg
            h.addRect(rect(406, 486, 270,  96))   // crossbar
            h.addRect(rect(676, 210,  52, 640))   // right leg = the flagstick
            // The pennant, flown high and breaking right.
            h.move(to:    pt(728, 224))
            h.addLine(to: pt(956, 314))
            h.addLine(to: pt(728, 404))
            h.closeSubpath()
            ctx.fill(h, with: .color(Sixes.cream))
        }
        .frame(width: size, height: size)
    }
}

private struct HeaderView: View {
    let header: SixesActivityAttributes.ContentState.Header

    var body: some View {
        HStack(spacing: 7) {
            HalvedMark(size: 12)
            Text(header.game)
                .font(Sixes.body(10, .bold))
                .tracking(1.1)
                .foregroundStyle(.white.opacity(0.82))
            if let chip = header.chip, !chip.isEmpty {
                // Orange, because across this set orange means *somebody did
                // this* or *this is not the standard case*. A carry is the
                // rules stepping in.
                Text(chip)
                    .font(Sixes.body(8.5, .bold))
                    .tracking(0.6)
                    .foregroundStyle(Sixes.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Sixes.orange.opacity(0.20),
                                in: RoundedRectangle(cornerRadius: 4,
                                                     style: .continuous))
            }
            Spacer(minLength: 4)
            Group {
                if let tail = header.tail, !tail.isEmpty {
                    // The tail carries the gold on its own, so the rest of
                    // the corner stays the quiet 50% every other card uses.
                    //
                    // `foregroundColor` rather than `foregroundStyle`: the
                    // style form that returns a `Text` — the one a `+`
                    // concatenation needs — is iOS 17, and this widget targets
                    // 16.2. Same reason `SplitNumber` uses it.
                    Text(header.segment)
                        .foregroundColor(header.accent.map(Sixes.side)
                                         ?? .white.opacity(0.50))
                    + Text(tail).foregroundColor(Sixes.gold)
                } else {
                    Text(header.segment)
                        .foregroundStyle(header.accent.map(Sixes.side)
                                         ?? .white.opacity(0.50))
                }
            }
            .font(Sixes.body(10, .semibold))
            .tracking(0.6)
            // Both labels stay on one line: the variant strings here are
            // longer than Sixes' and wrapped the row before it was pinned.
            .fixedSize(horizontal: true, vertical: false)
        }
    }
}

/// Scramble, Shamble, Better Ball and Irish Rumble — **one card, four games**
/// (`handoff-foursome-formats/HANDOFF.md` §6).
///
/// All four put a GROUP on the board against a field of groups, and the three
/// figures a golfer wants off the tee are the same in every one of them: his
/// team's net to par, his place, and the leader with the gap. What differs is
/// a title and one header corner, which the SERVER has already resolved — so
/// there is one layout, the way singles and fourball share `match`.
///
/// **No needle**, which is what makes it 120pt — the shortest card in the set,
/// 40pt clear of the ceiling. The row can only say *two sides splitting a
/// pool*, and a field of nine groups has neither. The payload still sends
/// `needle: {blue: 0, orange: 0}` because the key is required, and reading
/// those zeros as "no track" rather than drawing an empty one is this view's
/// job, not the server's.
///
/// **The score and the place are both mint** — the two figures the card exists
/// to answer, on one baseline. Mint is safe here for the reason it is not safe
/// on a cup card: there are no side colours to be confused with, and gold
/// keeps its separate job.
private struct FoursomeBoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HeaderView(header: state.header)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .lastTextBaseline, spacing: 11) {
                    // **White on the closing frame**, where the state slot
                    // keeps the mint: the score has stopped being a question
                    // and the place is the result.
                    SplitNumber(number: state.number)
                    Spacer(minLength: 8)
                    StateView(state: state.state,
                              colour: state.state.colour.map(Sixes.side))
                }
                FoursomeSidesView(sides: state.sides)
            }

            // Deliberately no needle and no pips row — see above.
            TeeRow(tee: state.tee)
            FooterView(footer: state.footer, thru: state.thru,
                       isStale: isStale)
        }
    }
}

/// `LEADER  Gunst · Maiolini…  −10        3 BACK`
///
/// A label, a team, their score, and the gap pushed to the far edge — the gap
/// is the figure a golfer acts on, so it gets the corner rather than trailing
/// a name of unpredictable length.
private struct FoursomeSidesView: View {
    let sides: [SixesActivityAttributes.ContentState.Side]

    var body: some View {
        if let side = sides.first {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let label = side.label, !label.isEmpty {
                    Text(label)
                        .font(Sixes.body(9.5, .bold))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.50))
                }
                Text(side.names)
                    .font(Sixes.body(12.5, .semibold))
                    .foregroundStyle(.white.opacity(0.90))
                    .lineLimit(1)
                    // The server has already cut this to whole names with an
                    // ellipsis; shrinking is the second line of defence, not
                    // the plan.
                    .minimumScaleFactor(0.85)
                if let score = side.note, !score.isEmpty {
                    Text(score)
                        .font(Sixes.body(12.5, .bold))
                        .foregroundStyle(.white.opacity(0.62))
                }
                Spacer(minLength: 6)
                if let gap = side.figure, !gap.isEmpty {
                    Text(gap)
                        .font(Sixes.body(9.5, .bold))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.50))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(minHeight: 15)
        }
    }
}

/// Both pairings, always named. **Never "you are 2 up"** — four golfers read the
/// same string, and the pairing changes at the turn, so a number without a name
/// is unreadable forty minutes later.
///
/// The rows do not reorder when the lead changes; the leader is marked instead.
private struct SidesView: View {
    let sides: [SixesActivityAttributes.ContentState.Side]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(sides, id: \.names) { side in
                HStack(spacing: 5) {
                    // The dot marks a SIDE. Triple Cup's line names both
                    // matches in running text — `You v. Naylor · 2 UP · Kelly
                    // v. Reid · 1 DN` — so there is no one side for a dot to
                    // stand for, and it sends an empty colour to say so.
                    if !side.colour.isEmpty {
                        Circle()
                            .fill(Sixes.side(side.colour))
                            .frame(width: 5, height: 5)
                    }
                    Text(side.names)
                        .font(Sixes.body(12, side.leading ? .bold : .regular))
                        .foregroundStyle(side.leading
                                         ? Sixes.side(side.colour)
                                         : .white.opacity(0.60))
                        .lineLimit(1)
                }
            }
        }
    }
}

/// The state of the MATCH, never the money. `DORMIE` is the one fact that
/// changes how the next hole gets played, and it is the word golfers say.
private struct StateView: View {
    let state: SixesActivityAttributes.ContentState.MatchState
    /// The fitted Survivor card colour-matches the count to its headline word.
    /// Nil everywhere else, which keeps every other card exactly as it was.
    var colour: Color? = nil

    var body: some View {
        // **One baseline, not two.** `DORMIE` over `2 TO PLAY` became
        // `DORMIE · 2 TO PLAY`, which is the arrangement Wolf and Triple Cup
        // were drawn with and is now the set's standard — the design packet
        // restated seven delivered cards to match rather than let the five new
        // ones read as a different family.
        //
        // Worth recording what it bought, because it is less than it looks:
        // 17pt, and only on the cards where this slot was the tallest thing in
        // its row, which on most of them it was not. It is here for
        // consistency, not for the height.
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(state.word)
                .font(Sixes.display(15, .bold))
                .tracking(0.2)
                .foregroundStyle(colour ?? .white.opacity(0.92))
            Text(state.toPlay)
                .font(Sixes.body(9, .bold))
                .tracking(0.4)
                .foregroundStyle(.white.opacity(0.55))
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Three bars: the whole shape of Sixes. **Identical in every state** — the one
/// element that never moves, so the eye learns where to look.
private struct PipsView: View {
    let pips: [String]

    var body: some View {
        // Match play has no pips — there are no segments to shape. An empty
        // HStack still spends the stack's spacing, which reads as a gap the
        // card did not ask for.
        if !pips.isEmpty {
            HStack(spacing: 5) {
                ForEach(Array(pips.enumerated()), id: \.offset) { _, pip in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Sixes.pip(pip))
                        .frame(height: 4)
                }
            }
        }
    }
}

/// Stake terms and money left, **the locked corner right**.
///
/// The lower-right corner is `THRU 12 · +7` on every card in the set — the
/// round behind you, against gross par — and it pairs with the locked
/// upper-right corner that rides in `header.segment`. This view's own comment
/// used to claim thru lived here while the code drew only context and money,
/// so every card that renders through `BoardView` sent the corner and dropped
/// it: Sixes, Sequoya, Banker, Skins, Nassau and Rabbit all shipped without
/// the half of the pair that survives the always-on state. Only Survivor's
/// footer ever drew it.
private struct FooterView: View {
    let footer: SixesActivityAttributes.ContentState.Footer
    var thru: String? = nil
    var isStale: Bool = false

    var body: some View {
        // **A no-stake round removes the footer, not the score.** Gross and
        // thru ride in the header instead (the server moves them), because a
        // row built to end in money whose right edge is permanently blank
        // looks like a failed fetch for eighteen holes.
        //
        // Staleness still claims the row: "no scores in a while" is a fault
        // report, and it outranks a layout rule.
        let hasThru = !(thru ?? "").isEmpty
        if isStale || hasThru || !footer.context.isEmpty
            || !footer.money.isEmpty {
            HStack(spacing: 8) {
                // The borrowed-slot tag. Quieter and smaller than the line it
                // introduces, because it names WHERE the news is from rather
                // than being the news.
                if !isStale, let label = footer.label, !label.isEmpty {
                    Text(label)
                        .font(Sixes.body(8.5, .bold))
                        .tracking(0.5)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Text(isStale ? "No scores in a while" : footer.context)
                    .font(Sixes.body(11))
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
                if !footer.money.isEmpty {
                    Text(footer.money)
                        .font(Sixes.body(11, .semibold))
                        .foregroundStyle(.white.opacity(0.66))
                }
                Spacer(minLength: 8)
                if let thru, !thru.isEmpty {
                    // Locked: never wraps, never yields to anything on its
                    // left. Same treatment Survivor's footer already gives it.
                    Text(thru)
                        .font(Sixes.body(11, .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }
}

/// Following — one card for every golfer you follow
/// (`handoff-follow-a-golfer`).
///
/// **Two to three golfers: a row each** — name, `game · course · thru N`, the
/// standing with its unit under it, and the money (mint up, clay down). Three
/// rows fit the 160pt ceiling. **Four or more: a summary** — how many, who, and
/// "Open Halved for the details", because a list that long cannot be read at a
/// glance and the app has the detail. It counts golfers, not rounds.
///
/// One golfer never reaches this view: his full card is the game's own card,
/// retitled by the server, which every installed build already draws.
private struct FollowingBoardView: View {
    let state: SixesActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HeaderView(header: state.header)
            if let rows = state.rows, !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        FollowingRowView(row: row)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    WhoRow(who: state.who)
                    Text(state.number.text)
                        .font(Sixes.display(30, .bold))
                        .tracking(-0.5)
                        .foregroundStyle(Sixes.mint)
                        .lineLimit(1)
                    if let names = state.ribbon, !names.isEmpty {
                        Text(names)
                            .font(Sixes.body(12))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            FooterView(footer: state.footer, thru: nil, isStale: isStale)
        }
    }
}

private struct FollowingRowView: View {
    let row: SixesActivityAttributes.ContentState.Row

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.label)
                    .font(Sixes.body(13, .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(row.note)
                    .font(Sixes.body(10.5))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                Text(row.text)
                    .font(Sixes.display(13, .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let unit = row.unit, !unit.isEmpty {
                    Text(unit)
                        .font(Sixes.body(8.5, .bold))
                        .tracking(0.5)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            Text(row.money ?? "")
                .font(Sixes.display(14, .bold))
                .monospacedDigit()
                .foregroundStyle(row.moneyColour == "orange" ? Sixes.orange
                                 : (row.moneyColour == "blue" ? Sixes.mint
                                    : .white.opacity(0.62)))
                .frame(width: 52, alignment: .trailing)
        }
    }
}

/// Honest about not knowing, rather than confidently wrong.  A board is money
/// information, and the wrong labels on the right numbers is the worst outcome
/// available to it.
private struct UnsupportedView: View {
    let header: SixesActivityAttributes.ContentState.Header

    var body: some View {
        HStack(spacing: 9) {
            HalvedMark(size: 15)
            VStack(alignment: .leading, spacing: 2) {
                Text(header.game)
                    .font(Sixes.body(10, .bold))
                    .tracking(1.1)
                    .foregroundStyle(.white.opacity(0.82))
                Text("Update Halved to follow this round here")
                    .font(Sixes.body(11))
                    .foregroundStyle(.white.opacity(0.60))
            }
            Spacer(minLength: 0)
        }
    }
}

/// The last state is not a scoreboard. What you won, and who to see.
///
/// **The replacement card, and only five games use it.** Sixes, Skins, Match,
/// Sequoya, Banker and Nassau end with nothing worth keeping — their running
/// frames are match rows and named sides, and when the matches settle there is
/// no board left, just empty slots. The other cards keep theirs: a headline, a
/// state slot and a personal line all still have something to say.
private struct FinalView: View {
    let header: SixesActivityAttributes.ContentState.Header
    let final: SixesActivityAttributes.ContentState.Final
    /// Drawn when there is one. Every card that signs off this way has been
    /// sending a footer and this view was dropping it — Nassau's `The range
    /// has converged` is the line that made that visible, since it is the
    /// card's own argument for why it never needed a special final until now.
    var footer: SixesActivityAttributes.ContentState.Footer? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HeaderView(header: header)
            Text(final.amount)
                .font(Sixes.display(36, .bold))
                .tracking(-1)
                .foregroundStyle(Sixes.mint)
            Text(final.detail)
                .font(Sixes.body(12))
                .foregroundStyle(.white.opacity(0.72))
            Text(final.collect)
                .font(Sixes.body(12, .semibold))
                .foregroundStyle(.white.opacity(0.92))
            if let footer, !footer.context.isEmpty || !footer.money.isEmpty {
                FooterView(footer: footer)
            }
        }
    }
}

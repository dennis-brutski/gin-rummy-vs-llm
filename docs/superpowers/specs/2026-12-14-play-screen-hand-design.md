# Play screen: your hand, your order: design

Status: approved by the owner, 2026-12-14.

- Prototype: https://claude.ai/artifact/B12yPciL6LbK6SPGjNzGVc, source in
  `docs/design/mockups/play-hand.html`. Where it and this document differ, this document wins.
- Background: NotebookLM notebook "Mobile card game UX/UI (gin rummy app)"
  (https://notebook.google.com/notebook/b3cc8908-9780-46e9-b564-9b4c688101a8).

## Why

Playing a hand does not feel good today. The owner's complaints:

1. You cannot put your cards in another order.
2. You do not easily see which card is new: it jumps into its sorted place, unmarked, while other
   cards may regroup.
3. When a card fits a run and a set (2♥ 3♥ 4♥ and two more 4s), the app picks one and you cannot
   play the other.

Found on the way: overlapping cards hide each other's suit, because the label sits in the middle
of the card. The approved mockup had it in the corner.

## Goals

- Your cards stay where you put them.
- A drawn card is obvious until your turn ends.
- You see every way to group your hand and choose the one you play, also for the score.
- Rank and suit of every card are readable, and every card is easy to tap.

## Non-goals

- No change for bots and models: their moves, prompts and training data stay as they are.
- No arranging in the spectator and replay screens. They keep their layout and only get the new
  card face.
- The defender's lay-offs stay automatic.
- No undo, sounds, card themes or landscape layout.

## Anti-goals

- The app moves cards between groups without being asked.
- A slip of the finger costs a hand.
- A prompt or legal-move list changes by accident, so old and new model results can no longer be
  compared.

## Constraints

- No new package.
- No backward compatibility: nobody plays yet.
- Everything a drag does can also be done with taps.

## Approaches

How your choice of melds reaches the score:

| Approach | Trade-off |
|---|---|
| **A. `Knock` can carry melds; the legal list stays as it is** | one new legality check; saves and replays work because the choice is in the action's id |
| B. One legal action per grouping | no new check, but it changes the models' prompts, the training positions and every bot |
| C. The screen remembers the choice outside the action | smallest engine change, but a replayed or continued game scores differently |

**Chosen: A** (Claude's call; the owner chose that the grouping counts).

## The hand

**Groups.** Your hand is a list of groups in your order. A group that is a valid set or run is
labelled `Set` or `Run` with a green line; any other group is labelled `Loose`.

- A new hand starts with the lowest-deadwood grouping: melds first, then one loose group.
- A drawn card becomes its own group at the end, with an amber ring and a `New` tag. It stays
  marked until you discard, also after you move it or sort.
- If you leave it there, it joins the last loose group when you discard. If there is none, it
  stays a group of its own.
- The order lives in memory only. A game continued after closing the app starts sorted.

**Moving.** Drag a card onto another: it goes before or after it, whichever half you drop on. Or
tap the card, press `Move`, and tap the card it should follow; `Start a new group` puts it in a
group of its own. You can rearrange while the opponent thinks.

**Discarding.** Tap a card, then `Discard K♦`. Dragging a card onto the discard pile also works.
A card you took from the discard pile this turn cannot be discarded: its button says `Keep it this
turn` and is disabled, and dragging it to the pile returns it to its place.

**Sort.** Each press shows the next grouping, lowest deadwood first, then starts over. After you
changed something by hand, it starts with the lowest. With more
than one, the button reads `Sort · 2 ways`. Only groupings where no loose card could still join a
meld are shown.

**Deadwood.** Counts the groups as they are on your table, and adds `· best 16` when another
grouping is lower. Today's number is already the best one, so this gives no new help.

## Layout and sizes

| | Size |
|---|---|
| Card | 72×102 dp, the same as the piles |
| Rank | 25 dp bold, top-left corner; suit 22 dp below it; large suit bottom right |
| Rows | at most 2, at most 7 cards each |
| Visible strip of a covered card | at most 56 dp; on a 390 dp wide screen about 55 dp with six cards and 46 dp with seven |

- A row breaks between groups where it can. It splits a loose group rather than a meld.
- Seven cards in a row is just under Android's 48 dp. We accept that so a meld is never split.
- On screens less than 700 dp high, the cards are 56 dp wide and everything on them shrinks in
  proportion. Nothing may be cut off at
  360×640 with text scale 1.3, as the existing test demands.
- The opponent's face-down cards move into their name bar to make room. While the opponent thinks,
  the thinking sign takes their place.
- The card face changes on every screen, since they share the widget. Sizes inside the card grow
  and shrink with its width.

**Motion.** Cards slide to their new place in about 0.4 s, a drawn card from the pile it came from.
With the system setting for less animation, they move at once.

## Knocking

1. Tap the card to discard. `Knock` appears when some grouping of the other ten cards has 10
   deadwood or less.
2. With more than one such grouping, a sheet asks `Which melds do you lay down?`. Each choice
   shows its melds, its deadwood and the cards your opponent could add. The lowest is preselected;
   the one on your table is marked `your table now`.
3. `Knock with 9` ends the hand. `Back` changes nothing.

- With one possible grouping there is nothing to choose, so `Knock` ends the hand directly.
- Gin and big gin never ask: there is no deadwood and the opponent cannot add cards, so the choice
  would change nothing. (The prototype shows the sheet for gin.)
- "Cards your opponent could add" leaves out cards in your hand and in the discard pile. It never
  looks at the opponent's hand.

## Engine

- `meldChoices(hand)`: the groupings where no loose card could still join a meld, lowest deadwood
  first. One long run counts once, not also as two short ones. The first has the same deadwood as `bestMelds`.
- `Knock(discard, {melds})`. Without `melds` it means the lowest-deadwood grouping, as today. The
  app sends `melds` whenever the sheet asked.
- The id with melds is `knock, discarding K♦, melding 2♥ 3♥ 4♥ / 7♦ 8♦ 9♦ 10♦`, always in the same
  order for the same melds. `actionFromId` reads it back.
- `legalActions` is unchanged and lists only the plain knock.
- `isLegal(state, action)` is true for every listed action, and for a knock with melds when the
  plain knock is listed, the melds are valid, share no card, come from the remaining ten cards and
  leave 10 deadwood or less. `apply`, `GameController` and `replaySteps` use it in place of
  looking in the list.
- `scoreHand` scores the knocker with the given melds; lay-offs and undercut follow from them.

## What changes where

| Part | Change |
|---|---|
| `engine/` melds, actions, game, scoring | as above |
| `app/` game controller, game store | check moves with `isLegal` |
| `app/` new hand arrangement class, no Flutter in it | groups, moving, sorting, adding and removing cards |
| `app/` table screen, new hand widget, new knock sheet | the new play screen |
| `app/` playing card, opponent's name bar | corner label, face-down cards |
| `2026-12-10-gin-rummy-vs-llm-design.md` | points here where this replaces it |

`HandView` stays for the spectator and replay screens.

## Testing

- **Engine:** the 2♥ 3♥ 4♥ 4♠ 4♣ hand offers both groupings; each scores with its own deadwood and
  lay-offs; a choice can turn a win into an undercut; invalid melds are refused (not a meld, a card
  used twice, a card not in hand, more than 10 deadwood); ids survive a round trip. The legal list
  for a fixed set of positions stays the same.
- **Hand arrangement:** a drawn card goes last and moves nothing else; moving, sorting and
  discarding keep every card exactly once.
- **Screen:** the new card is marked; move by tap and by drag; the knock sheet appears only with a
  choice; `Back` changes nothing; a game knocked with another grouping replays to the same score;
  360×640 at text scale 1.3 cuts nothing off.
- **By hand:** a few games on the S24 Ultra, before merging.

## Calls made while writing (approved with this document)

- No knock sheet when there is only one grouping, or for gin.
- An unmoved new card joins the loose group when you discard.
- The order is not saved when the app closes.
- You can only lay down complete groupings: not 7♦ 8♦ 9♦ with 10♦ kept loose, for example.

## Open risk

None of our sources tests auto-sort against arranging by hand in a rummy game. The choice rests on
the owner's experience, app store reviews and general usability research.

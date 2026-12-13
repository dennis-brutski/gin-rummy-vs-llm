/// The rules primer, sent as the system message unless the prompt is the
/// short form.
const String rulesPrimer = '''
You are playing gin rummy against one opponent.

Cards: a standard 52-card deck. Ace is low. Card values: ace 1, 2 to 10 face value, jack, queen and king 10 each.

Melds:
- A set is 3 or 4 cards of the same rank, e.g. 6♠ 6♦ 6♣ (a set, not a run).
- A run is 3 or more cards in a row of the same suit, e.g. 4♥ 5♥ 6♥ or 10♣ J♣ Q♣ K♣. A-2-3 of one suit is a run; Q-K-A is not. 7♠ 8♥ 9♠ is not a run: the suits differ.
- A card can be in only one meld at a time.
Deadwood is the total value of the cards that are not in any meld. Lower is better.

A turn: first draw one card, either the top card of the discard pile or the unknown top card of the stock. Then discard one card face up. You may not discard the card you just took from the discard pile.
On the very first turn the face-up card is offered first to the non-dealer, then to the dealer; whoever declines passes.

Ending a hand:
- Knock: if after your discard your deadwood is 10 or less, you may knock. The opponent then lays off cards that fit your melds. If the opponent's deadwood is not higher than yours, they undercut you and score the difference plus 25.
- Gin: if after your discard all 10 cards are in melds, you score 25 plus the opponent's deadwood, and they cannot lay off.
- If only 2 cards remain in the stock and nobody has knocked, the hand is a draw.
Otherwise the knocker scores the difference between the two deadwood totals. The game ends when a player reaches 100 points.

Good play: keep cards that are close to forming melds, throw away high cards that are not, watch which cards your opponent picks up and throws away, and knock when your deadwood is low.''';

// Whole playouts in native code: the same moves and points as FastHand (lib/src/rollout.dart) with netMoves, which
// test/native_playouts_test.dart proves. Not the same: it knows no draw after 20 turns without a stock draw, and big
// gin counts as gin. Also deals opponent hands with the dealing network.
// Build: rustc --edition 2021 -O -C target-cpu=native -C panic=abort --crate-type cdylib playout.rs -o libfastnet.so
include!("fastnet.rs");
include!("batch.rs");

const EVERY: u64 = 1 | 1 << 13 | 1 << 26 | 1 << 39;
const SUIT: u64 = (1 << 13) - 1;
const fn ranks(from: u32, to: u32) -> u64 { ((1u64 << to) - (1 << (from - 1))) * EVERY }
const R_1_11: u64 = ranks(1, 11);
const R_1_10: u64 = ranks(1, 10);
const R_1_9: u64 = ranks(1, 9);
const R_2_12: u64 = ranks(2, 12);
const R_3_13: u64 = ranks(3, 13);
// Cards whose points have a given bit set: 10 to king count 10.
const P1: u64 = ranks(1, 1) | ranks(3, 3) | ranks(5, 5) | ranks(7, 7) | ranks(9, 9);
const P2: u64 = ranks(2, 3) | ranks(6, 7) | ranks(10, 13);
const P4: u64 = ranks(4, 7);
const P8: u64 = ranks(8, 13);

fn points(b: u64) -> i32 {
    ((b & P1).count_ones() + 2 * (b & P2).count_ones() + 4 * (b & P4).count_ones() + 8 * (b & P8).count_ones()) as i32
}
fn bits(mut b: u64) -> impl Iterator<Item = u64> {
    std::iter::from_fn(move || { if b == 0 { return None; } let c = b & b.wrapping_neg(); b &= b - 1; Some(c) })
}
fn idx(c: u64) -> usize { c.trailing_zeros() as usize }
fn rank(c: u64) -> i32 { (idx(c) % 13) as i32 + 1 }

fn deadwood(hand: u64) -> i32 {
    let mut melds = [(0u64, 0i32); 40];
    let mut n = 0;
    let mut add = |m: u64| { melds[n] = (m, points(m)); n += 1; };
    let (a, b, c, d) = (hand & SUIT, hand >> 13 & SUIT, hand >> 26 & SUIT, hand >> 39 & SUIT);
    let three = (a & b & (c | d)) | (c & d & (a | b));
    for r in bits(three) {
        let all = r * EVERY;
        let held = hand & all;
        if held == all { add(all); for s in 0..4 { add(all & !(r << (13 * s))); } } else { add(held); }
    }
    let r3 = hand & hand >> 1 & hand >> 2 & R_1_11;
    let r4 = r3 & hand >> 3 & R_1_10;
    let r5 = r4 & hand >> 4 & R_1_9;
    for s in bits(r3) { add(7 * s); }
    for s in bits(r4) { add(15 * s); }
    for s in bits(r5) { add(31 * s); }
    fn most(hand: u64, melds: &[(u64, i32)]) -> i32 {
        let mut best = 0;
        for (i, &(m, p)) in melds.iter().enumerate() {
            if hand & m == m { best = best.max(p + most(hand & !m, &melds[i + 1..])); }
        }
        best
    }
    points(hand) - most(hand, &melds[..n])
}

fn completing(h: u64) -> u64 {
    let runs = (h >> 1 & h >> 2 & R_1_11) | (h >> 1 & h << 1 & R_2_12) | (h << 1 & h << 2 & R_3_13);
    let (mut once, mut twice) = (0, 0);
    for s in 0..4 { let r = h >> (13 * s) & SUIT; twice |= once & r; once |= r; }
    (runs | twice * EVERY) & !h
}

fn careful_takes(hand: u64, card: u64) -> bool {
    if completing(hand) & card == 0 { return false; }
    let now = deadwood(hand);
    bits(hand).any(|c| deadwood((hand | card) & !c) < now)
}

/// Careful's throw as an output of the network. `left[i]`: deadwood without card i.
fn careful_throw(hand: u64, pile: u64, thrown: i32, taken: u64, left: &[i32; 52]) -> usize {
    if deadwood(hand) == 0 { return 159; }
    let unseen = !(hand | pile);
    let (mut lowest, mut low, mut best, mut value) = (0u64, 0, 0u64, 0);
    for c in bits(hand & !taken) {
        let d = left[idx(c)];
        if lowest == 0 || d < low || (d == low && rank(c) > rank(lowest)) { lowest = c; low = d; }
        let outs = (completing(hand & !c) & unseen).count_ones() as i32;
        let v = -100 * d - 16 * d * thrown + 24 * outs * (15 - thrown).max(0);
        if best == 0 || v > value || (v == value && rank(c) > rank(best)) { best = c; value = v; }
    }
    if low == 0 { return 107 + idx(lowest); }
    if low <= 10 {
        let kept = hand & !lowest;
        let gins = bits(completing(kept) & unseen).filter(|&d| bits(kept).any(|c| deadwood((kept | d) & !c) == 0)).count() as i32;
        if 25878 - 152 * low * low - 1148 * thrown - 1202 * gins * gins > 0 { return 55 + idx(lowest); }
    }
    3 + idx(best)
}

/// Every set and run in the order of melds.dart, whose first best grouping the knocker lays down.
fn ordered_melds(hand: u64) -> Vec<u64> {
    let mut out = vec![];
    for r in 0..13 {
        let all = EVERY << r;
        let held = hand & all;
        match held.count_ones() {
            4 => { out.push(all); for s in 0..4 { out.push(all & !(1 << (r + 13 * s))); } }
            3 => out.push(held),
            _ => {}
        }
    }
    for s in 0..4 {
        for start in 0..11 {
            let mut run = 0;
            for r in start..13 {
                let c = 1u64 << (13 * s + r);
                if hand & c == 0 { break; }
                run |= c;
                if run.count_ones() >= 3 { out.push(run); }
            }
        }
    }
    out
}
/// Calls `f` with every grouping (melds, loose cards), in the order of allArrangements.
fn groupings(loose: u64, melds: &[u64], chosen: &mut Vec<u64>, f: &mut impl FnMut(&[u64], u64)) {
    f(chosen, loose);
    for (i, &m) in melds.iter().enumerate() {
        if loose & m == m { chosen.push(m); groupings(loose & !m, &melds[i + 1..], chosen, f); chosen.pop(); }
    }
}
fn fits(meld: u64, c: u64) -> bool {
    let first = meld & meld.wrapping_neg();
    if rank(first) == rank(1 << (63 - meld.leading_zeros())) { return meld.count_ones() == 3 && rank(c) == rank(first); }
    let last = 1u64 << (63 - meld.leading_zeros());
    (rank(first) > 1 && c == first >> 1) || (rank(last) < 13 && c == last << 1)
}
/// The most points of `loose` that can be laid off.
fn laid_off(loose: u64, melds: &mut [u64]) -> i32 {
    let mut best = 0;
    for c in bits(loose) {
        for i in 0..melds.len() {
            if fits(melds[i], c) { melds[i] |= c; best = best.max(points(c) + laid_off(loose & !c, melds)); melds[i] &= !c; }
        }
    }
    best
}
/// Points for the knocker; below 0 for an undercut.
fn score(knocker: u64, defender: u64, gin: bool) -> i32 {
    if gin { return 25 + deadwood(defender); }
    let mut best: Option<(i32, u32, Vec<u64>)> = None;
    groupings(knocker, &ordered_melds(knocker), &mut vec![], &mut |m, loose| {
        let k = (points(loose), loose.count_ones());
        if best.as_ref().map_or(true, |b| k < (b.0, b.1)) { best = Some((k.0, k.1, m.to_vec())); }
    });
    let (mine, _, mut melds) = best.unwrap();
    let mut theirs = i32::MAX;
    groupings(defender, &ordered_melds(defender), &mut vec![], &mut |_, loose| theirs = theirs.min(points(loose) - laid_off(loose, &mut melds)));
    if theirs <= mine { -(mine - theirs + 25) } else { theirs - mine }
}

/// y += the columns of the non-zero inputs, in order; eight at a time, with the same sums.
fn add_columns(x: &[f32], w: &[f32], y: &mut [f32]) {
    let o = y.len();
    let mut some = [(0f32, 0usize); 8];
    let mut n = 0;
    let mut flush = |some: &[(f32, usize)]| {
        if some.len() == 8 {
            let c: [&[f32]; 8] = std::array::from_fn(|i| &w[some[i].1 * o..(some[i].1 + 1) * o]);
            let v: [f32; 8] = std::array::from_fn(|i| some[i].0);
            for k in 0..o {
                let mut t = y[k];
                for i in 0..8 { t += unsafe { *c[i].get_unchecked(k) } * v[i]; }
                y[k] = t;
            }
        } else {
            for &(v, i) in some { for (t, c) in y.iter_mut().zip(&w[i * o..(i + 1) * o]) { *t += c * v; } }
        }
    };
    for (i, &v) in x.iter().enumerate() {
        if v != 0.0 { some[n] = (v, i); n += 1; if n == 8 { flush(&some); n = 0; } }
    }
    flush(&some[..n]);
}
/// The layers from `from` on, for the sums `y` that enter the ReLU before them.
fn rest(net: &Net, from: usize, y: Vec<f32>) -> Vec<f32> {
    let mut x = y;
    for (w, b) in &net.layers[from..] {
        for v in x.iter_mut() { *v = v.max(0.0); }
        let mut y = b.clone();
        add_columns(&x, w, &mut y);
        x = y;
    }
    x
}
fn forward(net: &Net, x: &[f32]) -> Vec<f32> {
    let mut y = net.layers[0].1.clone();
    add_columns(x, &net.layers[0].0, &mut y);
    rest(net, 1, y)
}

#[derive(Clone)]
struct Hand {
    turn: usize, phase: usize, forced: bool, hands: [u64; 2], stock_count: usize, pile: u64, top: u64,
    known: [u64; 2], threw: [u64; 2], refused: [u64; 2], offered: u64, taken: u64, thrown: i32,
    scores: [i64; 2], passes: i64, order: Vec<u64>, points: Option<i32>,
    /// Per seat, the most points it knocks with: 10, or 0 to wait for gin until its last turn.
    knock_at: [i32; 2],
}
impl Hand {
    /// The network's move.
    fn choose(&self, net: &Net) -> usize {
        if self.forced { return 0; }
        let mut x = [0f32; INPUTS];
        let left = self.fill(&mut x);
        self.pick(&forward(net, &x), &left)
    }

    /// Sets the inputs of the network in `x`, all 0 before. Returns the deadwood without each card, for `pick`.
    fn fill(&self, x: &mut [f32]) -> [i32; 52] {
        let (t, hand) = (self.turn, self.hands[self.turn]);
        let mut cards = |at: usize, b: u64| for c in bits(b) { x[at + idx(c)] = 1.0; };
        cards(0, hand);
        cards(52, self.pile);
        cards(104, self.top);
        cards(156, self.known[1 - t]);
        cards(208, self.threw[1 - t]);
        cards(260, self.taken);
        let comp = completing(hand);
        cards(371, comp & !self.pile);
        cards(428, self.refused[1 - t]);
        let part = |a: i64, b: f64| (a as f64 / b) as f32;
        x[312 + self.phase] = 1.0;
        x[315] = part(self.scores[t], 100.0);
        x[316] = part(self.scores[1 - t], 100.0);
        x[317] = part(self.stock_count as i64, 31.0);
        x[318] = part(self.thrown as i64, 30.0);
        let mut left = [0i32; 52];
        let mut lowest = 999;
        for c in bits(hand) {
            let d = deadwood(hand & !c);
            left[idx(c)] = d;
            x[319 + idx(c)] = part(d as i64, 100.0);
            lowest = lowest.min(d);
        }
        x[423] = part(deadwood(hand) as i64, 100.0);
        if hand.count_ones() == 11 { x[424] = part(lowest as i64, 100.0); }
        if self.phase != 2 && self.top != 0 {
            let after = bits(hand).map(|c| deadwood((hand | self.top) & !c)).min().unwrap();
            x[425] = part(after as i64, 100.0);
            x[426] = if comp & self.top != 0 { 1.0 } else { 0.0 };
        }
        x[427] = part((comp & !self.pile).count_ones() as i64, 20.0);
        let careful = if self.phase == 2 { careful_throw(hand, self.pile, self.thrown, self.taken, &left) }
            else if careful_takes(hand, self.top) { 2 } else if self.phase == 0 { 1 } else { 0 };
        x[480 + careful] = 1.0;
        left
    }

    /// The best legal move by the network's outputs `y`.
    fn pick(&self, y: &[f32], left: &[i32; 52]) -> usize {
        let (t, hand) = (self.turn, self.hands[self.turn]);
        if self.phase == 0 { return if y[2] > y[1] { 2 } else { 1 }; }
        if self.phase == 1 { return if y[2] > y[0] { 2 } else { 0 }; }
        let knock_at = if self.stock_count <= 3 { 10 } else { self.knock_at[t] };
        let (mut best, mut value, mut gin) = (0, f32::NEG_INFINITY, None);
        let mut offer = |m: usize| if y[m] > value { value = y[m]; best = m; };
        for c in bits(hand & !self.taken) {
            let i = idx(c);
            offer(3 + i);
            if left[i] == 0 { gin = Some(107 + i); offer(107 + i); } else if left[i] <= knock_at { offer(55 + i); }
        }
        if gin.is_some() && deadwood(hand) == 0 { offer(159); }
        if best == 159 { gin.unwrap() } else { best }
    }

    fn play(&mut self, m: usize, stock: &[u64]) {
        let t = self.turn;
        match m {
            0 => {
                self.refused[t] |= self.offered;
                self.stock_count -= 1;
                self.hands[t] |= stock[self.stock_count];
                self.phase = 2;
                self.forced = false;
                self.offered = 0;
            }
            1 => {
                self.passes += 1;
                self.turn = 1 - t;
                self.offered = 0;
                if self.passes == 2 { self.phase = 1; self.forced = true; }
            }
            2 => {
                self.hands[t] |= self.top;
                self.known[t] |= self.top;
                self.pile &= !self.top;
                self.taken = self.top;
                self.phase = 2;
                self.offered = 0;
                self.order.pop();
                self.top = self.order.last().copied().unwrap_or(0);
            }
            3..=54 => {
                let c = 1u64 << (m - 3);
                self.hands[t] &= !c;
                self.known[t] &= !c;
                self.threw[t] |= c;
                self.order.push(c);
                self.pile |= c;
                self.top = c;
                self.offered = c;
                self.thrown += 1;
                self.taken = 0;
                self.turn = 1 - t;
                self.phase = 1;
                if self.stock_count <= 2 { self.points = Some(0); }
            }
            _ => {
                let gin = m >= 107;
                let c = 1u64 << (m - if gin { 107 } else { 55 });
                let p = score(self.hands[t] & !c, self.hands[1 - t], gin);
                self.points = Some(if t == 0 { p } else { -p });
            }
        }
    }
}

/// The hand that `state` describes, with the player's cards for the opponent's too.
unsafe fn start_hand(state: *const i64) -> Hand {
    let s = |i: usize| *state.add(i);
    let u = |i: usize| s(i) as u64;
    Hand {
        turn: s(0) as usize, phase: s(1) as usize, forced: s(2) != 0, hands: [u(3); 2], stock_count: s(4) as usize, pile: u(5), top: u(6),
        known: [u(7), u(8)], threw: [u(9), u(10)], refused: [u(11), u(12)], offered: u(13), taken: u(14), thrown: s(15) as i32,
        scores: [s(16), s(17)], passes: s(18), order: (0..s(19) as usize).map(|i| u(20 + i)).collect(), points: None, knock_at: [10; 2],
    }
}

/// Plays `moves` out on every deal. `state`: turn, phase, forced, own hand, stock cards, pile, top, known 0/1,
/// threw 0/1, refused 0/1, offered, taken, thrown, scores 0/1, passes, pile cards, then those, bottom first.
/// `knock_at`: the player's `Hand::knock_at` after each move, then the opponent's on each deal.
/// `hands`: the opponent's per deal; `stocks`: its stock, top last. Per deal and move, `out` gets the
/// points of the player whose turn it is and a number that depends on all moves played.
#[no_mangle]
pub unsafe extern "C" fn play_out(net: *const Net, state: *const i64, deals: usize, hands: *const i64, stocks: *const i64, moves: *const i64, move_count: usize, knock_at: *const i64, out: *mut i64) {
    let start = start_hand(state);
    let (me, count) = (start.turn, start.stock_count);
    for d in 0..deals {
        let stock = std::slice::from_raw_parts(stocks.add(d * count) as *const u64, count);
        for k in 0..move_count {
            let mut h = start.clone();
            h.hands[1 - me] = *hands.add(d) as u64;
            h.knock_at[me] = *knock_at.add(k) as i32;
            h.knock_at[1 - me] = *knock_at.add(move_count + d) as i32;
            let mut trace = 0i64;
            let mut m = *moves.add(k) as usize;
            // shortcut: 300 moves end a hand nobody ends, as a draw. The engine's own rule, a draw after 20 turns
            // without a stock draw, is not here.
            for n in 0.. {
                h.play(m, stock);
                trace = (trace * 163 + m as i64 + 1) % 1_000_000_007;
                if h.points.is_some() || n >= 300 { break; }
                m = h.choose(&*net);
            }
            let p = h.points.unwrap_or(0) as i64;
            *out.add(2 * (d * move_count + k)) = if me == 0 { p } else { -p };
            *out.add(2 * (d * move_count + k) + 1) = trace;
        }
    }
}

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E3779B97F4A7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
        z ^ (z >> 31)
    }
    fn unit(&mut self) -> f64 { (self.next() >> 11) as f64 / (1u64 << 53) as f64 }
}
/// Deals the opponent's `missing` cards from `unseen` one by one with the guessing network, whose inputs
/// for the view are the first ones of net_input; 53 more say what is dealt; the rest of `unseen`, shuffled, is the stock.
#[no_mangle]
pub unsafe extern "C" fn deal_hands(net: *const Net, known: u64, unseen: u64, missing: usize, count: usize, seed: u64, hands: *mut i64, stocks: *mut i64) {
    let net = &*net;
    let mut rng = Rng(seed);
    let (w, b) = &net.layers[0];
    let own = net.input.len() - 53;
    let base: Vec<f32> = net.input[..own].iter().map(|&v| v as f32).collect();
    let mut seen = b.clone();
    add_columns(&base, &w[..own * b.len()], &mut seen);
    let add = |y: &mut [f32], input: usize, v: f32| for (t, c) in y.iter_mut().zip(&w[input * b.len()..]) { *t += c * v; };
    let odds = |y: &[f32], free: u64| -> [f64; 52] {
        let top = bits(free).map(|c| y[idx(c)]).fold(f32::NEG_INFINITY, f32::max);
        let mut p = [0.0; 52];
        for c in bits(free) { p[idx(c)] = ((y[idx(c)] - top) as f64).exp(); }
        p
    };
    let mut first = None;
    let stock_count = unseen.count_ones() as usize - missing;
    for d in 0..count {
        let mut dealt = 0u64;
        let mut y0 = seen.clone();
        for left in (1..=missing).rev() {
            let free = unseen & !dealt;
            let p = if dealt == 0 && first.is_some() { first.unwrap() } else {
                let mut y = y0.clone();
                add(&mut y, own + 52, left as f32 / 10.0);
                let p = odds(&rest(net, 1, y), free);
                if dealt == 0 { first = Some(p); }
                p
            };
            let mut at = rng.unit() * bits(free).map(|c| p[idx(c)]).sum::<f64>();
            let mut pick = 0;
            for c in bits(free) { pick = c; at -= p[idx(c)]; if at < 0.0 { break; } }
            dealt |= pick;
            add(&mut y0, own + idx(pick), 1.0);
        }
        *hands.add(d) = (known | dealt) as i64;
        let stock = std::slice::from_raw_parts_mut(stocks.add(d * stock_count), stock_count);
        for (i, c) in bits(unseen & !dealt).enumerate() { stock[i] = c as i64; }
        for i in (1..stock_count).rev() { stock.swap(i, (rng.next() % (i as u64 + 1)) as usize); }
    }
}

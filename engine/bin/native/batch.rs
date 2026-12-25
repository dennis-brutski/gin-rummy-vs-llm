// Playouts side by side: `play_out_batched` keeps all playouts of a decision going together and asks the network about
// all their positions at once. One thread owns the network (the graphics card, or this processor) and answers all
// requests waiting at that moment as one batch. Part of playout.rs.
use std::ffi::{c_char, c_void, CStr};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Mutex;

const INPUTS: usize = 640;
const OUTPUTS: usize = 160;

/// `card_run` of card.cpp: runs the network on `pieces` blocks of rows. Null, or why it failed.
type CardRun = unsafe extern "C" fn(card: *mut c_void, pieces: usize, inputs: *const *const f32, rows: *const usize, outputs: *const *mut f32) -> *const c_char;

extern "C" {
    fn _exit(code: i32) -> !;
}

/// What answers the requests.
enum Engine {
    Rust(*const Net),
    Card(CardRun, *mut c_void),
}
// Only the batcher's thread uses it, and nobody changes a network that plays.
unsafe impl Send for Engine {}

/// Rows of inputs and the place for their outputs. Both belong to the caller, who waits until `done`.
struct Request { inputs: *const f32, rows: usize, outputs: *mut f32, done: Sender<()> }
unsafe impl Send for Request {}

#[derive(Default)]
struct Counts { batches: AtomicU64, rows: AtomicU64, nanos: AtomicU64 }

pub struct Batcher { requests: Mutex<Sender<Request>>, counts: Arc<Counts> }

impl Engine {
    fn serve(self, requests: Receiver<Request>, counts: Arc<Counts>) {
        while let Ok(first) = requests.recv() {
            let mut batch = vec![first];
            batch.extend(requests.try_iter());
            let began = std::time::Instant::now();
            unsafe { self.run(&batch); }
            counts.nanos.fetch_add(began.elapsed().as_nanos() as u64, Ordering::Relaxed);
            counts.batches.fetch_add(1, Ordering::Relaxed);
            counts.rows.fetch_add(batch.iter().map(|r| r.rows as u64).sum::<u64>(), Ordering::Relaxed);
            for request in &batch { let _ = request.done.send(()); }
        }
    }

    unsafe fn run(&self, batch: &[Request]) {
        match self {
            Engine::Rust(net) => {
                let net: &Net = &**net;
                for request in batch {
                    for r in 0..request.rows {
                        let x = std::slice::from_raw_parts(request.inputs.add(r * INPUTS), INPUTS);
                        let y = std::slice::from_raw_parts_mut(request.outputs.add(r * OUTPUTS), OUTPUTS);
                        y.copy_from_slice(&forward(net, x));
                    }
                }
            }
            Engine::Card(card_run, card) => {
                let inputs: Vec<*const f32> = batch.iter().map(|r| r.inputs).collect();
                let rows: Vec<usize> = batch.iter().map(|r| r.rows).collect();
                let outputs: Vec<*mut f32> = batch.iter().map(|r| r.outputs).collect();
                let failed = (*card_run)(*card, batch.len(), inputs.as_ptr(), rows.as_ptr(), outputs.as_ptr());
                if !failed.is_null() {
                    // The whole program ends here: every isolate waits for an answer that will not come.
                    eprintln!("the network failed on a batch of {} positions: {}", rows.iter().sum::<usize>(), CStr::from_ptr(failed).to_string_lossy());
                    _exit(1);
                }
            }
        }
    }
}

impl Batcher {
    fn start(engine: Engine) -> *const Batcher {
        let (requests, waiting) = channel();
        let counts = Arc::new(Counts::default());
        let shared = Arc::clone(&counts);
        std::thread::spawn(move || engine.serve(waiting, shared));
        Box::into_raw(Box::new(Batcher { requests: Mutex::new(requests), counts }))
    }

    /// Fills `outputs` with the network's answers to the rows of `inputs`; waits for them.
    fn ask(&self, inputs: &[f32], outputs: &mut [f32]) {
        let (done, answered) = channel();
        let request = Request { inputs: inputs.as_ptr(), rows: inputs.len() / INPUTS, outputs: outputs.as_mut_ptr(), done };
        self.requests.lock().unwrap().send(request).unwrap();
        answered.recv().unwrap();
    }
}

/// A batcher that runs `net` on its own thread, for the tests.
#[no_mangle]
pub unsafe extern "C" fn batcher_rust(net: *const Net) -> *const Batcher { Batcher::start(Engine::Rust(net)) }
/// A batcher that runs the network of `card`, made by card.cpp, with its `card_run`.
#[no_mangle]
pub unsafe extern "C" fn batcher_card(card_run: CardRun, card: *mut c_void) -> *const Batcher { Batcher::start(Engine::Card(card_run, card)) }
/// So far: batches, positions in them, and nanoseconds in the network.
#[no_mangle]
pub unsafe extern "C" fn batcher_counts(batcher: *const Batcher, out: *mut u64) {
    let counts: &Counts = &(*batcher).counts;
    *out = counts.batches.load(Ordering::Relaxed);
    *out.add(1) = counts.rows.load(Ordering::Relaxed);
    *out.add(2) = counts.nanos.load(Ordering::Relaxed);
}

/// One playout of `play_out_batched`.
struct Playout<'a> { hand: Hand, stock: &'a [u64], trace: i64, played: usize, left: [i32; 52], at: usize }
impl<'a> Playout<'a> {
    /// Plays `m` and the forced moves after it. False once the playout has ended.
    fn advance(&mut self, m: usize) -> bool {
        let mut m = m;
        loop {
            self.hand.play(m, self.stock);
            self.trace = (self.trace * 163 + m as i64 + 1) % 1_000_000_007;
            self.played += 1;
            // The limit of `play_out`: the first move and 300 more.
            if self.hand.points.is_some() || self.played > 300 { return false; }
            if !self.hand.forced { return true; }
            m = 0;
        }
    }

    /// Writes the points for `me` and the trace.
    unsafe fn write(&self, me: usize, out: *mut i64) {
        let p = self.hand.points.unwrap_or(0) as i64;
        *out.add(2 * self.at) = if me == 0 { p } else { -p };
        *out.add(2 * self.at + 1) = self.trace;
    }
}

/// `play_out` with all playouts side by side, asking `batcher` instead of a network: the same arguments and results.
#[no_mangle]
pub unsafe extern "C" fn play_out_batched(batcher: *const Batcher, state: *const i64, deals: usize, hands: *const i64, stocks: *const i64, moves: *const i64, move_count: usize, knock_at: *const i64, out: *mut i64) {
    let start = start_hand(state);
    let (me, count) = (start.turn, start.stock_count);
    let mut going: Vec<Playout> = Vec::with_capacity(deals * move_count);
    for d in 0..deals {
        let stock = std::slice::from_raw_parts(stocks.add(d * count) as *const u64, count);
        for k in 0..move_count {
            let mut hand = start.clone();
            hand.hands[1 - me] = *hands.add(d) as u64;
            hand.knock_at[me] = *knock_at.add(k) as i32;
            hand.knock_at[1 - me] = *knock_at.add(move_count + d) as i32;
            let mut playout = Playout { hand, stock, trace: 0, played: 0, left: [0; 52], at: d * move_count + k };
            if playout.advance(*moves.add(k) as usize) { going.push(playout); } else { playout.write(me, out); }
        }
    }
    let mut inputs: Vec<f32> = Vec::new();
    let mut outputs: Vec<f32> = Vec::new();
    while !going.is_empty() {
        inputs.clear();
        inputs.resize(going.len() * INPUTS, 0.0);
        outputs.resize(going.len() * OUTPUTS, 0.0);
        for (playout, x) in going.iter_mut().zip(inputs.chunks_exact_mut(INPUTS)) { playout.left = playout.hand.fill(x); }
        (*batcher).ask(&inputs, &mut outputs);
        for (playout, y) in going.iter_mut().zip(outputs.chunks_exact(OUTPUTS)) {
            let m = playout.hand.pick(y, &playout.left);
            if !playout.advance(m) { playout.write(me, out); }
        }
        going.retain(|playout| playout.hand.points.is_none() && playout.played <= 300);
    }
}

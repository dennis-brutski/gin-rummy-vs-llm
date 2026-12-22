//! Scratch bridge: likely opponent hands. Arg: seed. In: a move request with "count"; out: [[hand, weight, stock...], ...], stock top first.
use gin_house::{api, belief::{align_worlds_to_neural_belief, sample_worlds_mcmc, PublicInfo}, cards::Rng, json::Json, seq_belief::load_global_seq_belief_net};
use std::io::{BufRead, Write};
const THIN: usize = 8; // The chain moves slowly: keep every 8th hand.
fn main() {
    let net = load_global_seq_belief_net(concat!(env!("CARGO_MANIFEST_DIR"), "/models/seq_belief_tier4.bin")).expect("belief net");
    let mut rng = Rng::from_seed(std::env::args().nth(1).expect("seed").parse().expect("seed"));
    let mut out = std::io::stdout();
    for line in std::io::stdin().lock().lines() {
        let line = line.expect("line");
        let (view, profile, _) = api::parse_move_request(&line).expect("request");
        let count = Json::parse(&line).unwrap().get("count").and_then(|v| v.as_i64()).expect("count") as usize;
        let info = PublicInfo::derive_with_seq_net(&view, &profile, &net);
        let mut worlds = sample_worlds_mcmc(&info, count * THIN, 0, false, &mut rng);
        align_worlds_to_neural_belief(&info, &mut worlds, 0.45);
        let rows: Vec<String> = worlds.iter().skip(THIN - 1).step_by(THIN).map(|w| {
            let stock: Vec<String> = w.stock[..w.stock_len as usize].iter().map(|c| c.to_string()).collect();
            format!("[{},{},{}]", w.opp_mask, w.weight, stock.join(","))
        }).collect();
        writeln!(out, "[{}]", rows.join(",")).unwrap();
        out.flush().unwrap();
    }
}

//! The network's arithmetic: same order of sums as NetWeights.forward, so the same float32 results.
pub struct Net { layers: Vec<(Vec<f32>, Vec<f32>)>, input: Vec<f64>, output: Vec<f32> }
#[no_mangle] pub extern "C" fn net_new(inputs: usize, outputs: usize) -> *mut Net {
    Box::into_raw(Box::new(Net { layers: vec![], input: vec![0.0; inputs], output: vec![0.0; outputs] }))
}
/// Adds a layer of zeros; the caller fills the returned columns (ins * outs), then the biases (outs).
#[no_mangle] pub unsafe extern "C" fn net_layer(n: *mut Net, ins: usize, outs: usize) -> *mut f32 {
    (*n).layers.push((vec![0.0; ins * outs], vec![0.0; outs]));
    (*n).layers.last_mut().unwrap().0.as_mut_ptr()
}
#[no_mangle] pub unsafe extern "C" fn net_bias(n: *mut Net) -> *mut f32 { (*n).layers.last_mut().unwrap().1.as_mut_ptr() }
#[no_mangle] pub unsafe extern "C" fn net_input(n: *mut Net) -> *mut f64 { (*n).input.as_mut_ptr() }
#[no_mangle] pub unsafe extern "C" fn net_output(n: *mut Net) -> *mut f32 { (*n).output.as_mut_ptr() }
#[no_mangle] pub unsafe extern "C" fn net_forward(n: *mut Net) {
    let n = &mut *n;
    let mut x: Vec<f32> = n.input.iter().map(|&v| v as f32).collect();
    let last = n.layers.len() - 1;
    for (i, (w, b)) in n.layers.iter().enumerate() {
        let mut y = b.clone();
        for (v, column) in x.iter().zip(w.chunks_exact(b.len())) {
            if *v != 0.0 { for (o, c) in y.iter_mut().zip(column) { *o += c * v; } }
        }
        if i < last { for o in y.iter_mut() { *o = o.max(0.0); } }
        x = y;
    }
    n.output.copy_from_slice(&x);
}

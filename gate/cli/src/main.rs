//! The gate's command-line shell. It is in the Rust dialect and not proved, so it is
//! memory-safe only. The decision comes from `gate::decide`, which is proved.
//!
//! Usage: `gate_cli TOKENS STATE < request`
//!   TOKENS: one token per line: `id agent action target scope issued_at ttl`
//!   STATE:  the spent token ids, one per line (created if missing; any
//!           other read error is fatal)
//!   request on stdin: `agent action target scope now`
//! Prints `ALLOW` or `DENY`. On ALLOW the granted id is appended to STATE,
//! by writing `STATE.tmp` and renaming it over STATE.
//! It takes no lock: callers that can run at once must hold one (the hook does).
//! Exit codes: 0 decision made, 2 usage or input error.

use gate::{decide, Decision, Request, Token};
use std::fs;
use std::io::{self, ErrorKind, Read};
use std::process::exit;

fn fail(msg: &str) -> ! {
    eprintln!("gate: {msg}");
    exit(2);
}

fn numbers(line: &str) -> Vec<u64> {
    line.split_whitespace()
        .map(|w| w.parse::<u64>().unwrap_or_else(|_| fail("not a number")))
        .collect()
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        fail("usage: gate_cli TOKENS STATE < request");
    }

    let tokens_text = fs::read_to_string(&args[1]).unwrap_or_else(|_| fail("cannot read TOKENS"));
    let mut tokens: Vec<Token> = Vec::new();
    for line in tokens_text.lines().filter(|l| !l.trim().is_empty()) {
        let n = numbers(line);
        if n.len() != 7 || n.iter().take(5).any(|&x| x > 255) || n[5] > u32::MAX as u64 || n[6] > u32::MAX as u64 {
            fail("bad token line");
        }
        tokens.push(Token {
            id: n[0] as u8,
            agent: n[1] as u8,
            action: n[2] as u8,
            target: n[3] as u8,
            scope: n[4] as u8,
            issued_at: n[5] as u32,
            ttl: n[6] as u32,
        });
    }

    // A missing state file means nothing is spent yet. Any other read error
    // (permissions, a directory, bad UTF-8) is fatal: reading it as empty
    // would re-enable every spent token.
    let state_text = match fs::read_to_string(&args[2]) {
        Ok(text) => text,
        Err(e) if e.kind() == ErrorKind::NotFound => String::new(),
        Err(_) => fail("cannot read STATE"),
    };
    let mut used: Vec<u8> = Vec::new();
    for line in state_text.lines().filter(|l| !l.trim().is_empty()) {
        let n = numbers(line);
        if n.len() != 1 || n[0] > 255 {
            fail("bad state line");
        }
        used.push(n[0] as u8);
    }

    let mut input = String::new();
    io::stdin().read_to_string(&mut input).unwrap_or_else(|_| fail("cannot read request"));
    let n = numbers(input.lines().next().unwrap_or(""));
    if n.len() != 5 || n[0] > 255 || n[1] > 255 || n[2] > 255 || n[3] > 255 || n[4] > u32::MAX as u64 {
        fail("request must be: agent action target scope now");
    }
    let req = Request {
        agent: n[0] as u8,
        action: n[1] as u8,
        target: n[2] as u8,
        scope: n[3] as u8,
    };
    let now = n[4] as u32;

    match decide(&tokens, &mut used, &req, now) {
        Decision::Allow => {
            // Write a temporary file and rename it over STATE, so a crash
            // leaves either the old state or the new one, never half of it.
            let text: String = used.iter().map(|id| format!("{id}\n")).collect();
            let tmp = format!("{}.tmp", args[2]);
            fs::write(&tmp, text).unwrap_or_else(|_| fail("cannot write STATE"));
            fs::rename(&tmp, &args[2]).unwrap_or_else(|_| fail("cannot write STATE"));
            println!("ALLOW");
        }
        Decision::Deny => println!("DENY"),
    }
}

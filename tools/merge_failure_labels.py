"""Merge the per-pass failure labels (evidence/failure_analysis/*/labels.jsonl plus the hand-entered first pass)
into runs/final/failure_labels.jsonl and failure_summary.csv. Run after scripts/collect.py."""
import json, collections, csv
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
S = ROOT / 'evidence' / 'failure_analysis'
res = [json.loads(l) for l in (ROOT/'runs/final/all_results.jsonl').open()]
idx = {(r['source_run'], r['sample'], r['format'], r['problem']): r for r in res}
out = []
by_gen = {r['gen_id']: r for r in res}
def add(src, sample, fmt, problem, category, verdict, confidence, cause, latent=None, batch='', gen_id=None):
    # the pilot run holds three models, so its rows are looked up by gen_id
    r = by_gen.get(gen_id) if gen_id else idx.get((src, sample, fmt, problem))
    assert r is not None, (src, sample, fmt, problem)
    out.append({"model": r['model'], "set": r['set'], "problem": problem, "format": fmt, "source_run": src, "sample": sample,
                "gen_id": r['gen_id'], "fails_primary": not r['pass_primary'], "category": category, "verdict": verdict,
                "confidence": confidence, "root_cause": cause, "latent_second_defect": latent, "analysis_batch": batch})
for name, prob in (('topup_haiku_i2c_master', 'i2c_master'), ('topup_slave_spi_uart', None), ('gptoss_easy', None), ('gptoss_hard', None)):
    for l in (S/name/'labels.jsonl').open():
        x = json.loads(l)
        add(x['source_run'], x['sample'], x['format'], x.get('problem') or prob, x['category'], x['verdict'], x['confidence'],
            x['root_cause'], x.get('latent_second_defect'), name)
H, SN = 'haiku_fmt_%s_%s', 'sonnet_fmt_%s_%s'
first = [  # first analysis pass (first 10 samples per cell); every cause confirmed by patch + re-simulation
 (H,'i2c_slave','table',1,'unfinished-code','design_error','Read-data state is an unfinished stub: only bit 7 is ever driven.'),
 (H,'i2c_slave','table',5,'pointer-or-register-map','design_error','Pointer decoded with 2 bits, so writes to registers 4..255 alias onto 0..3.'),
 (H,'i2c_slave','wave',2,'bit-or-byte-framing','design_error','Bit counter reaches 8 one edge early; the slave reads its own bit 0 as the master ACK.'),
 (H,'i2c_slave','wave',3,'bit-or-byte-framing','design_error','3-bit counter makes the release-for-master-ACK branch unreachable.'),
 (SN,'i2c_slave','prose',3,'address-notation','design_error',"Compares against 7'h1E: 0x3C taken as the 8-bit address byte and halved."),
 (SN,'i2c_slave','prose',7,'address-notation','design_error',"Compares against 7'h1E."),
 (SN,'i2c_slave','prose',9,'address-notation','design_error',"Compares against 7'h1E."),
 (SN,'i2c_slave','table',1,'address-notation','design_error',"Compares against 7'h1E."),
 (H,'spi_master','prose',2,'back-to-back-transfer','design_error','Next byte MSB loaded onto mosi_o at the last trailing edge in CPHA=1; bit 0 of the current byte is lost.'),
 (H,'spi_master','prose',4,'back-to-back-transfer','design_error','Same CPHA=1 hand-over bug.'),
 (H,'spi_master','prose',7,'back-to-back-transfer','design_error','Same CPHA=1 hand-over bug.'),
 (H,'spi_master','table',8,'back-to-back-transfer','design_error','Same CPHA=1 hand-over bug.'),
 (H,'spi_master','table',9,'back-to-back-transfer','design_error','Same CPHA=1 hand-over bug.'),
 (H,'spi_master','prose',9,'syntax-or-undeclared','design_error','sck_o port never assigned (clock generated in an internal reg). Latent: CPHA=1 hand-over bug.'),
 (H,'spi_master','table',4,'interrupt-or-counter','design_error','SPIF set after every transfer; block counter ICNT unused.'),
 (H,'spi_master','wave',8,'fifo-or-status-flags','design_error','Counts the byte in flight toward WFFULL, so it rises with 3 bytes waiting.'),
 (H,'spi_master','combined',4,'fifo-or-status-flags','design_error','Prefetch register makes the write FIFO effectively 5 deep; WFFULL late.'),
 (SN,'spi_master','prose',2,'clock-or-baud-timing','design_error','CPHA test inverted: shifts on leading edges in CPHA=0.'),
 (H,'uart_fifo','combined',8,'back-to-back-transfer','design_error','Receiver busy for the full 64-cycle stop bit; falls behind a 63-cycle back-to-back sender.'),
 (H,'uart_fifo','table',1,'back-to-back-transfer','design_error','Same full-stop-bit busy bug.'),
 (H,'uart_fifo','table',3,'back-to-back-transfer','design_error','Same full-stop-bit busy bug.'),
 (H,'uart_fifo','table',4,'back-to-back-transfer','design_error','Same full-stop-bit busy bug.'),
 (H,'uart_fifo','table',9,'back-to-back-transfer','design_error','Same full-stop-bit busy bug.'),
 (H,'uart_fifo','wave',7,'syntax-or-undeclared','design_error','Undeclared placeholder identifier txd_o_dummy_unused. Latent: full-stop-bit busy bug.'),
 (H,'i2c_master','prose',1,'iff-keyword','design_error','SystemVerilog keyword iff used as a signal name.'),
 (H,'i2c_master','combined',2,'iff-keyword','design_error','Keyword iff used as a signal name; renamed copy still fails on a second defect.'),
 (H,'i2c_master','combined',3,'iff-keyword','design_error','Keyword iff used as a signal name.'),
 (H,'i2c_master','combined',8,'iff-keyword','design_error','Keyword iff used as a signal name.'),
 (SN,'i2c_master','prose',8,'iff-keyword','design_error','Keyword iff used as a signal name.'),
 (H,'i2c_master','prose',4,'bus-timing-minimum','testbench_stricter_than_spec','SCL pulled low before a first START; not forbidden in prose. Passes since the testbench was relaxed.'),
 (H,'i2c_master','table',7,'bus-timing-minimum','testbench_stricter_than_spec','SCL pulled low before a first START; not forbidden in table. Passes since the testbench was relaxed.'),
 (H,'i2c_master','table',3,'prescaler-or-timer','implicit_in_format','Free-running prescale counter loaded with 0xFFFF and never restarted; exceeded the original time limit. Still fails under the relaxed testbench.'),
 (H,'i2c_master','table',6,'clock-stretching','design_error','STOP timing wrong when the slave stretches the clock.'),
 (H,'i2c_master','wave',3,'clock-stretching','design_error','STOP timing wrong when the slave stretches the clock.'),
 (H,'i2c_master','wave',4,'clock-stretching','design_error','STOP timing wrong when the slave stretches the clock.'),
 (H,'i2c_master','prose',0,'status-flags','design_error','IF/TIP raised before the STOP is sent.'),
 (H,'i2c_master','wave',6,'status-flags','design_error','IF/TIP raised before the STOP is sent.'),
 (H,'i2c_master','prose',3,'command-sequencing','design_error','SCL not held low between commands.'),
 (H,'i2c_master','prose',7,'prescaler-or-timer','design_error','Timer bug.'),
 (H,'i2c_master','table',1,'prescaler-or-timer','design_error','Timer bug.'),
 (H,'i2c_master','combined',1,'prescaler-or-timer','design_error','Timer bug.'),
 (H,'i2c_master','table',2,'bus-timing-minimum','design_error','SCL period of 2P where 4P is the minimum.'),
 (SN,'i2c_master','wave',2,'status-flags','implicit_in_format','IF set at the ninth SCL falling edge exactly as wave Diagrams 5/7/9 draw it; a command written in that window is mishandled.'),
]
for pat, prob, fmt, s, cat, ver, cause in first:
    add(pat % (prob, fmt), s, fmt, prob, cat, ver, 'patched', cause, None, 'first_pass')
# the single pilot failure (labelled in runs/pilot/labels.csv; patch in evidence/failure_analysis/pilot/)
add('pilot', 3, 'table', 'spi_slave_rx', 'bit-or-byte-framing', 'design_error', 'patched',
    'Final byte assembled as {shift_reg[5:0], mosi} (7 bits) instead of {shift_reg[6:0], mosi}; bit 7 of every byte is lost. The table states [6:0].', None, 'pilot', gen_id='ee473c40')
keys = collections.Counter(o['gen_id'] for o in out)
assert max(keys.values()) == 1
fails = {r['gen_id'] for r in res if not r['pass_primary']}
lab = {k for k in keys}
print('labelled', len(out), 'primary failures', len(fails), 'unlabelled failures', len(fails - lab), 'labelled but passing', len(lab - fails))
for k in sorted(fails - lab): print('  unlabelled', k)
for o in out:
    if not o['fails_primary']: print('  passes now:', o['source_run'], o['sample'], o['verdict'])
with (ROOT/'runs/final/failure_labels.jsonl').open('w') as f:
    for o in out: f.write(json.dumps(o) + '\n')
F = ['prose', 'table', 'wave', 'combined']; c = collections.defaultdict(collections.Counter)
for o in out:
    if o['fails_primary']: c[o['model'], o['set'], o['problem'], o['category']][o['format']] += 1
with (ROOT/'runs/final/failure_summary.csv').open('w', newline='') as f:
    w = csv.writer(f); w.writerow(['model', 'set', 'problem', 'category'] + F + ['total'])
    for k, v in sorted(c.items(), key=lambda x: (x[0][:3], -sum(x[1].values()))): w.writerow(list(k) + [v[x] for x in F] + [sum(v.values())])
print(collections.Counter(o['verdict'] for o in out if o['fails_primary']), collections.Counter(o['confidence'] for o in out if o['fails_primary']))
for m, st in sorted({(o['model'], o['set']) for o in out}):
    agg = collections.defaultdict(collections.Counter)
    for o in out:
        if o['fails_primary'] and (o['model'], o['set']) == (m, st): agg[o['category']][o['format']] += 1
    print('\n', m, st)
    for cat, v in sorted(agg.items(), key=lambda x: -sum(x[1].values())): print('   %3d' % sum(v.values()), [v[x] for x in F], cat)

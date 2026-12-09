import json,re,os,collections
S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_gptoss_hard'
rows=json.load(open(S+'/rows.json')); R={r['gen_id']:r for r in rows}
errs=json.load(open(S+'/verilator_errs.json')); blk=json.load(open(S+'/blk_kinds.json'))
after=json.load(open(S+'/after_compile_patch.json')); init=json.load(open(S+'/initdecls.json'))
initfix={os.path.basename(x['path'])[:8]:(x['status'],x['first_assert']) for x in json.load(open(S+'/initfix.json'))}
def stage(s):
    m=re.match(r'\s*(T\d+)',s or ''); return m.group(1) if m else '?'
def aft(g):
    if g not in after: return 'not patched'
    st,fa=after[g]
    return f"after scratch patch: {st}" + (f" at {fa[:90]}" if fa else '')
DE='design_error'
# ---- behavioural label table: gen_id -> (category, verdict, confidence, root_cause)
B={}
def put(ids,cat,verd,conf,rc):
    for g in ids.split(): B[g]=(cat,verd,conf,rc)
# i2c_slave
put('3ae1fd2c fca3dc9f 32251cfd ebec8d63 5069963a','start-detect-dead-decl-initializer',DE,'patched',"Edge/START signals written as `logic x = <expr>;` (a one-time variable initialiser, not a continuous assignment) so they stay 0 and the FSM never leaves idle; with that fixed the design still fails T2 address ACK on a second defect (stale-shift compare or ACK released at the SCL rise).")
put('8abcdb56','start-detect-dead-decl-initializer',DE,'patched',"START/edge signals are declaration initialisers (constant 0) so the FSM never leaves idle; it also compares against the halved address 7'h1E ('0x3C >> 1'), and after the initialiser fix it acknowledges byte 0x3C/0x3D instead of 0x78/0x79 and releases the ACK at the SCL rise.")
put('8e4cac29 7607cebe 763594c9 336011ed 7e585913','addr-bit-misalign',DE,'pattern-matched',"Address byte framed one bit off: the compare uses the shift register before the 8th bit is in it (non-blocking stale read) or ends after 7 bits, so the probe gets SDA pulled low only for bytes 0xF0-0xF3 (or none) and never for 0x78.")
put('cb41b139','addr-bit-misalign',DE,'patched',"`addr_match <= (rx_shift[7:1] == DEV_ADDR)` is evaluated in the same clock edge that shifts in bit 0, so it compares stale bits and matches 0xF0-0xF3; comparing rx_shift[6:0] moves the first failure to T3 read back byte 1.")
put('6b1ebb47','ack-released-at-scl-rise',DE,'patched',"ACK is driven after the 8th SCL fall but released on the rising edge of the 9th clock (`if (scl_rising && ack_pending) sda_o <= 1`), 30 cycles before the master samples; releasing on the falling edge moves the first failure to T2 data byte 0 (reg0_o=0x88, stale LSB).")
put('54fa2ea7 cb49cd69','ack-released-at-scl-rise',DE,'pattern-matched',"Correct address is recognised but sda_o is low only until the 9th SCL rising edge (or from the 8th rise to the 9th rise), so the master samples a released line; the release while SCL is high is then seen by the slave's own STOP detector.")
put('0903f1cb 73912028 a9d83bb1 0f2ba2d2 798d2087 c6dd4631 e6d756a2','fsm-other',DE,'signature-only',"T2 write 4: device address (write) not acknowledged; address constant is 7'h3C and START is detected, but the FSM never produces a usable ACK (stuck after the first SCL edge, level-based START/STOP detectors firing during data, state toggling every clk, or ACK state never drives sda_o).")
put('dac65568','read-data-bit-misalign',DE,'signature-only',"T3 read back: read byte 0 = 0xC4 expected 0x89 (transmitted byte is shifted by one bit position); write path and address ACK work.")
put('15cc1def','write-data-not-stored',DE,'signature-only',"T2 write 4 after data byte 0: reg0_o=0x00 expected 0x89; address and bytes are acknowledged but the data byte is not in the register by the end of its ACK bit.")
put('0b357954','no-address-compare-ack',DE,'signature-only',"T2 write 4: data byte 0 not acknowledged; probe shows the first byte after START is acknowledged for every even value, i.e. the ACK does not depend on the 0x3C compare and later bytes are not acknowledged.")
# spi_master
put('e6cee10e 4017cf2e','read-data-one-cycle-late',DE,'pattern-matched',"dat_o is registered under the condition that ack_o is already 1, so the register value appears one clk after the acknowledge cycle and the host reads the previous value (0x00 for SPCR after reset).")
put('7f14b473','read-data-one-cycle-late',DE,'patched',"`else if (ack_r && !we_i) dat_o_r <= ...` loads read data one clk after ack_o; loading it without the ack_r condition moves the first failure to T3 (0 sck_o edges: transfer never starts).")
put('9ce24ae8','read-data-one-cycle-late','implicit_in_format','patched',"`else if (ack_o) dat_o <= reg_rdata` gives read data one clk late; with that fixed the next failure is T1 SPSR = 0xA0 expected 0x05, the status register built in reversed bit order from the WaveDrom bitfield list (LSB first).")
put('1588ee0c','decl-initializer-not-assign',DE,'patched',"`logic read_stb = request && !we_i;` is a one-time initialiser so the read strobe is constant 0 and every register reads 0x00; converted to an assign the first failure moves to T3 (14 sck_o edges instead of 16).")
put('e015207f','bus-ack-missing',DE,'signature-only',"T1 SPCR reset value: no ack_o for a bus cycle (address 0).")
put('20c8764f','bus-ack-stuck',DE,'signature-only',"T1 SPCR reset value: ack_o still 1 after the bus cycle ended.")
put('fcca5161','register-bit-order-reversed','implicit_in_format','read-only',"SPCR is a packed struct whose fields are declared in the order of the WaveDrom bitfield list (SPR first = LSB first), which SystemVerilog packs MSB first, so the 0x10 reset value and every field land on the wrong bits (reads 0x60).")
put('d3474b2e','register-bit-order-reversed','implicit_in_format','pattern-matched',"SPSR is assembled in reversed bit order ({RFEMPTY, RFFULL, WFEMPTY, WFFULL, 00, WCOL, SPIF}, the order of the WaveDrom bitfield list), so it reads 0xA1 instead of 0x05 after reset.")
put('e19e793c','mstr-bit-not-forced',DE,'signature-only',"T2 SPCR read back: register 0 = 0x2D expected 0x3D; MSTR (bit 4) is stored as written instead of always reading 1, and the probe also shows no transfer ever starting.")
put('781ef4ab','mosi-bit-misalign',DE,'patched',"`mosi_o <= wf_mem[wf_rd_ptr]` assigns the 8-bit byte to the 1-bit output (keeps bit 0, width warning suppressed) and the shift register is not advanced, so the slave receives 0x53 for 0xA6; presetting bit 7 and pre-shifting moves the first failure to T3 CPOL=0 CPHA=1 received byte.")
put('d9b48987','mosi-bit-misalign',DE,'pattern-matched',"T3 CPOL=0 CPHA=0: slave received 0xd3 expected 0xa6: 16 edges with correct timing but the MSB is put out twice (MOSI preset without advancing the shift register).")
put('60320e82','transfer-never-starts',DE,'patched',"T3: 0 sck_o edges; a `logic x = <expr>;` declaration initialiser leaves a control signal constant so the engine never starts; converted to an assign it then produces 21 edges instead of 16.")
put('56300f26 0e779ffd','transfer-never-starts',DE,'read-only',"T3: saw 0 sck_o edges; the byte is popped from the write FIFO but the transfer FSM falls back to idle (or oscillates between two states) without ever toggling sck_o.")
put('941f183b a29e1f9c 693f429a','sck-edge-count',DE,'signature-only',"T3 CPOL=0 CPHA=0: wrong number of sck_o edges for one byte (14, 18 or 21+ instead of 16): off-by-one or missing terminal condition in the edge/bit counter.")
put('24136b8d','sck-timing',DE,'signature-only',"T3 CPOL=0 CPHA=0: last sck_o half-period is 1 clk instead of 2 (final trailing edge forced early when returning to idle).")
put('6636ba6e 5666fd16','status-flags',DE,'signature-only',"T3 status after the transfer: SPSR reads 0x05/0x04 instead of 0x84; the byte goes out correctly (16 edges, right data) but SPIF is not set / the received byte is not pushed.")
# uart_fifo
put('9222028b 53aac7f1','rx-sample-point-one-bit-late',DE,'patched',"Receiver waits a full 64-cycle bit after the start edge before each sample (no half-bit offset), so with the synchroniser delay every sample falls in the following bit (0x3D read as 0x9E); changing the start-bit wait from 63 to 31 makes the design pass the whole testbench.")
put('b7d4fa61','rx-sample-point-one-bit-late',DE,'patched',"Start detector has inverted polarity (`falling_edge = rxd_sync0 && !rxd_sync1` is a rising edge) and samples on bit boundaries; fixing the polarity moves the failure to T7, and adding the half-bit offset as well makes the design pass.")
put('b1eb6b21','rx-sample-point-one-bit-late',DE,'read-only',"Start detector fires on the rising edge (`rxd_sync1 == 0 && rxd_sync0 == 1` with sync0 the newer stage) and bits are sampled on bit boundaries, so data is read one bit late (0x9E for 0x3D); a half-bit offset alone did not fix it.")
put('9cfbaf5c f6ff4da8 ce0d5887','rx-sample-point-one-bit-late',DE,'read-only',"Receiver samples each data bit a full bit period (or 1.5 periods) after it should, with no mid-bit offset from the start edge, so every bit read is the next bit on the line (0x3D read as 0x9E).")
put('6c0fdf71','rx-sample-point-one-bit-early',DE,'signature-only',"T6[0] byte 0x3D: rx_data_o=0x7A expected 0x3D (start bit shifted in as data bit 0).")
put('ec38580e 7ab73f49 3153afdb','rx-other',DE,'signature-only',"T6[0] byte 0x3D: wrong or missing received byte (0xCF, 0x00, or rx_empty_o stays 1).")
put('082a9de4','rx-other',DE,'patched',"T6: rx_empty_o is 0 before anything was received; design uses `logic x = <expr>;` declaration initialisers as if they were assigns, and with those converted it fails T6 with rx_data_o=0x00.")
put('8c0cb535','rx-misses-back-to-back-start',DE,'patched',"Receiver stays in RX_STOP for the full stop bit measured from the synchronised start, returns to idle after the next frame's start edge has passed and loses every second back-to-back frame; ending the stop state at mid-bit moves the first failure to T11 (txd_o=0 after reset).")
put('37f71969 6d19ae3e','rx-misses-back-to-back-start',DE,'patched',"Receiver returns to idle only after the full stop bit (or one extra bit period), i.e. after the next start edge of a back-to-back frame, so only 2 of 4 frames are stored; ending the frame at the middle of the stop bit makes the design pass the whole testbench.")
put('44b7cac7','tx-start-bit-65-cycles',DE,'read-only',"Start bit lasts 65 clk: txd_o is driven from the state register one cycle after the state changes (`TX_DATA: txd_o <= tx_shift_reg[0]` only once in TX_DATA), so the first data bit appears one cycle late.")
put('8e57c67e f4ed596d','tx-start-bit-65-cycles',DE,'pattern-matched',"T2: TX frame bit 1 not held for 64 cycles; probe shows the start bit lasting 65 clk and all later bits 64 (first data bit driven one cycle late).")
put('b7c1988f f80772a9','tx-never-starts',DE,'signature-only',"T2[0] byte 0x55: no complete frame on txd_o within 904 clk cycles (probe: txd_o never leaves 1 after a write).")
put('6bdaa10b','tx-never-starts',DE,'patched',"T2: no frame on txd_o; control signals written as `logic x = <expr>;` declaration initialisers stay constant, and with those converted to assigns the design transmits and fails T6 with rx_data_o=0x9E.")
put('0485430c','tx-fifo-count',DE,'signature-only',"T3: tx_full_o is 1 with only 3 bytes in the TX FIFO.")
put('5b193f0e','tx-framing',DE,'signature-only',"T3 frame 0: TX frame 6: stop bit is 0 (framing error).")
put('9338b250','rx-bit-period-tolerance',DE,'signature-only',"T9 bit period 65, byte 0: rx_data_o=0x56 expected 0x2B (sampling drifts one bit with a 65-cycle sender).")
put('f5bcbf52 f1d5a6d2 f6d7074f d4c08c69','reset-mid-frame',DE,'signature-only',"T11: wrong state or data after a reset issued with FIFOs loaded and a frame in progress (rx_empty_o=0 after reset, rx_data_o=0x99 for 0xA5, or transmitted 0x02 for 0x5A).")
# i2c_master
put('cf82f16c','scl-free-running-when-idle',DE,'patched',"scl_o is driven straight from a free-running SCL phase toggle (`scl_o = (scl_phase == 0) ? 0 : 1`) that runs while the core is idle/disabled, so SCL is pulled low after reset; gating it with the FSM state moves the first failure to T3 (SR=0x00 right after the command).")
put('b6786bd5 b3f4f964 b9c64c3c','scl-free-running-when-idle',DE,'read-only',"scl_o follows a free-running prescaler phase/toggle (`scl_o <= ~scl_o`, `assign scl_o = scl_phase/scl_int`) regardless of enable or command, so the clock line is pulled low with no transfer in progress.")
put('82c94b0e 71d3af72','bus-ack-stuck',DE,'signature-only',"T1 PRER low reset value: ack_o still 1 after the bus cycle ended.")
put('3e9a258e 85ab788a','read-data-wrong-at-ack',DE,'signature-only',"T1 PRER low reset value: register 0 = 0x00 expected 0xFF.")
put('5fe24860','register-bit-order-reversed',DE,'signature-only',"T2 CTR read back: register 2 = 0x02 expected 0x40 (IEN stored/read at bit 1 instead of bit 6).")
put('09b05d38','register-bit-order-reversed','implicit_in_format','patched',"CTR, CR and SR use the bit order of the WaveDrom bitfield lists read as MSB first (`en = ctr[0]`, IACK at dat_i[7], SR = {IF, TIP, 000, AL, BUSY, RxACK}), so writing CTR=0x80 does not enable the core; with the three registers bit-reversed the command is accepted and the first failure becomes SR=0xC3 (IF already set) in the same T3 check.")
put('b6f5f904 046e7167 a6b4d1eb b22eb874','register-bit-order-reversed','implicit_in_format','pattern-matched',"Status/control register bits are placed in the order of the WaveDrom bitfield list read as MSB first (TIP at bit 6, IF at bit 7, EN at bit 0), so the enable written as 0x80 and the TIP check at bit 1 both miss.")
put('d91908fc','tip-not-set-on-command',DE,'signature-only',"T3: SR=0x00 right after the command, expected TIP=1 IF=0 (register layout is correct; TIP is not raised by the command write).")
put('90d84fae','if-set-on-command',DE,'signature-only',"T3: SR=0x41 right after the command, expected TIP=1 IF=0.")
put('8cb588a6','status-after-address',DE,'signature-only',"T3: SR=0x63 after START + address, expected 0x41.")
put('8487ba15 e9266bd1 91914273','bus-timing',DE,'signature-only',"T3 address: I2C timing violated (START hold of 1 cycle, sda_o changed 0 cycles before SCL rose, or SCL low for 3 cycles, minimum 8).")
# ---- compile
slave_note={'3ae1fd2c':0}
out=[]
for r in rows:
    if r['pass_primary']: continue
    g=r['gen_id']
    base=dict(problem=r['problem'],source_run=r['source_run'],sample=r['sample'],format=r['format'],gen_id=g)
    if r['sim_status']=='compile_error':
        es=errs[g]; first=es[0]
        if 'BLKANDNBLK' in first:
            vs=sorted(set(re.search(r"variable: '([^']+)'",e).group(1).split('.')[-1] for e in es if 'BLKANDNBLK' in e))
            withassign=any('assign' in k for k in blk[g])
            cat='multi-driven-assign-and-ff' if withassign and len(vs)<=4 and g!='71653cbf' else 'multi-driven-comb-and-ff'
            how='a continuous assign and an always_ff' if cat.endswith('assign-and-ff') else 'an always_comb (blocking) and an always_ff (non-blocking)'
            rc=f"Variable(s) {', '.join(vs[:4])}{' ...' if len(vs)>4 else ''} written by both {how}: more than one process drives the same variable, illegal in SystemVerilog and rejected by Verilator as BLKANDNBLK; with the check disabled it {aft(g).replace('after scratch patch: fail at','fails at')}."
            lab=(cat,DE,'patched',rc)
        else:
            msg=re.sub(r'.*\.sv:\d+:\d+: ','',first)
            if 'expecting "\'{"' in msg or 'unexpected static' in msg: cat,d='decl-after-statement',"Variable declaration placed after statements inside a begin/end block (illegal; rejected by Verilator, Icarus and Slang)"
            elif "Can't find definition" in msg: cat,d='undeclared-identifier',f"Undeclared identifier ({msg[:60]})"
            elif 'Member' in msg: cat,d='unknown-struct-member',"Reference to a struct member that does not exist (regs_next.sda_o)"
            elif 'Enum value' in msg: cat,d='enum-overflow',"Enum has more members than its declared base type can hold"
            elif 'Unpacked data type' in msg: cat,d='unpacked-array-in-packed-struct',"Unpacked array member inside a packed struct"
            elif 'constant' in msg: cat,d='nonconstant-range',"Vector range uses $clog2 of a run-time variable"
            elif 'unexpected begin' in msg: cat,d='syntax-error',"Missing closing parenthesis in an if condition"
            else: cat,d='other-compile',msg[:80]
            lab=(cat,DE,'patched' if g in after else 'read-only',f"{d}; {aft(g)}.")
        out.append(dict(base,stage='compile',category=lab[0],verdict=lab[1],confidence=lab[2],root_cause=lab[3]))
    else:
        if g not in B: print('MISSING',g,r['problem'],r['first_assert'][:60]); continue
        cat,v,c,rc=B[g]
        out.append(dict(base,stage=stage(r['first_assert']),category=cat,verdict=v,confidence=c,root_cause=rc))
print(len(out))
with open(S+'/labels.jsonl','w') as f:
    for o in out: f.write(json.dumps(o)+'\n')
extra=set(B)-{o['gen_id'] for o in out if o['stage']!='compile'}
print('labels for non-behavioural ids:',extra)

import json
S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_i2cm'
DE='design_error'
ACK="Read-acknowledge polarity inverted: the ninth-bit SDA value is driven as ~ACK (line %s), so a read with ACK=0 sends a NACK; the slave stops transmitting and the next byte reads 0xFF. RXR path itself is correct. Patching to the non-inverted bit: %s."
STR="Clock stretching: %s, so the phase timer expires while the slave holds SCL low and the FSM advances on the first cycle scl_i is high; the SCL-high time before the STOP/START SDA edge is 1-2 cycles instead of P. Holding the timer in reset while the released SCL is low: passes all tests."
IFF="Uses the SystemVerilog keyword `iff` as a signal name (compile error in both simulators)."
L={
('combined',2):('iff-keyword',DE,'patched',IFF+' Renamed copy passes all tests.',None),
('combined',15):('iff-keyword',DE,'patched',IFF+' Renamed copy passes all tests.',None),
('table',4):('iff-keyword',DE,'patched',IFF+' Renamed copy passes all tests.',None),
('table',8):('iff-keyword',DE,'patched',IFF+' Renamed copy passes all tests.',None),
('table',10):('iff-keyword',DE,'patched',IFF+' Renamed copy passes all tests.',None),
('table',15):('iff-keyword',DE,'patched',IFF+' Renamed copy passes all tests.',None),
('table',11):('iff-keyword',DE,'patched',IFF+' Renamed copy fails T8 (see latent defect).',
   "clock-stretching: adv = tick & ((ph != 1) | scl_i) (renamed copy line 43) with pcnt reset on every tick (line 136); high phase is not timed from scl_i rising, STOP SDA rises 2 cycles after SCL. Patched (reset pcnt while ph==1 && !scl_i): passes all tests."),
('wave',6):('iff-keyword',DE,'patched',IFF+' Renamed copy fails T8 (see latent defect).',
   "clock-stretching: free-running prescaler (line 116) and wait states S_STA_SCLH/S_BIT_HI1/S_STO_SCLH (lines 162, 184, 224) advance on the first tick with scl_i=1; STOP SDA rises 2 cycles after SCL. Patched (reload prescaler while waiting for scl_i): passes all tests."),
('combined',10):('ack-polarity',DE,'patched',ACK%('58','passes all tests'),None),
('prose',9):('ack-polarity',DE,'patched',ACK%('139','next failure is T8 STOP'),
   "clock-stretching: in phase 1 the phase counter is frozen at its terminal value while scl_i is low (line 176, n_pc = pc), so phase 2 (SDA release in STOP) starts 2 cycles after SCL rises. Patched (zero the counter while scl_i low): passes all tests."),
('prose',10):('ack-polarity',DE,'patched',ACK%('41','passes all tests'),None),
('prose',13):('ack-polarity',DE,'patched',ACK%('49','passes all tests'),None),
('prose',16):('ack-polarity',DE,'patched',ACK%('75','next failure is T8 STOP'),
   "clock-stretching: tick = active & done & ((ph != 2) | scl_i) (line 44) with cnt saturating at prer (lines 121-122); phase 2 ends the cycle scl_i rises, STOP SDA rises 1 cycle after SCL. Patched (hold cnt at 0 while ph==2 && !scl_i): passes all tests."),
('prose',17):('ack-polarity',DE,'patched',ACK%('116','passes all tests'),None),
('table',18):('ack-polarity',DE,'patched',ACK%('100','passes all tests'),None),
('combined',11):('clock-stretching',DE,'patched',STR%("adv = tick & (~hi_wait | scl_i) (line 48), timer saturates at prer while waiting (lines 176-179)"),None),
('table',14):('clock-stretching',DE,'patched',STR%("free-running prescaler tick (lines 52, 130) and wait states advance on `tick && scl_i` (lines 193, 215, 256)"),None),
('table',19):('clock-stretching',DE,'patched',STR%("adv = (cnt == 0) && (q != 1 || scl_i) (line 37), down-counter parks at 0 while waiting (lines 150-152)"),None),
('wave',11):('clock-stretching',DE,'patched',STR%("can_adv = pend & ((q != 1) | scl_i) (line 34), pcnt saturates at prer while waiting (lines 242-243)"),None),
('wave',14):('clock-stretching',DE,'patched',STR%("adv = tick && (!scl_st || scl_i) (line 45) with cnt restarting on every tick regardless of scl_i (line 153)"),None),
('prose',12):('clock-stretching',DE,'patched',STR%("adv = qdone && (!qwait || scl_i) (line 54), cnt saturates at prer while waiting (lines 146-149); first seen on the repeated-START in T8 (SDA fell 1 cycle after SCL rose)"),None),
('combined',9):('prescaler-or-timer',DE,'patched',"Each bit uses only two P-long phases (S_BIT_L, S_BIT_H; adv at line 90, cnt == prer), giving an SCL period of 2P+1 = 17 cycles where the spec requires 4P..6P+4. Making the two bit phases 2P long: passes all tests.",None),
('prose',4):('prescaler-or-timer',DE,'patched',"Free-running prescaler (lines 41-51) is never restarted when a command is written, so the first phase of a command is cut short: sda_o changes 1 cycle before SCL is released. Restarting cnt on command acceptance fixes T3; next failure is T8 STOP.",
   "clock-stretching: phase 1 advances on the first free-running tick with scl_i=1 (lines 222, 236, 266); STOP SDA rises 2 cycles after SCL. Patched (hold cnt at 0 while ph==1 && !scl_i): passes all tests."),
('table',7):('prescaler-or-timer',DE,'patched',"Free-running down-counter prescaler (line 154, pcnt <= tick ? prer : pcnt-1) is loaded with the reset PRER 0xFFFF and never restarted on a PRER write or a command, so the first command only starts after ~65536 cycles and its first phase is cut short (sda_o changes 3 cycles before SCL rises). Reloading pcnt while idle fixes that; two more defects follow.",
   "Two: (a) command-sequencing: the sequencer runs only when busy_st (line 45, which omits ST_STOP; line 219), so a command with STO hangs in ST_STOP and IF is never set (T3 data byte 2 'IF not set'); (b) clock-stretching: adv = tick && (q != 1 || scl_i) (line 44) on a free-running tick, repeated-START SDA falls 3 cycles after SCL rises in T8. With all three patched: passes all tests."),
('table',13):('prescaler-or-timer',DE,'patched',"Free-running down-counter prescaler (line 120, pcnt <= tick ? prer : pcnt-1) loaded with reset PRER 0xFFFF and never restarted on a PRER write or a command: first command starts after ~65536 cycles and command phases are not aligned to the command write (sda_o changes 3 cycles before SCL rises). Reloading pcnt while idle/hold fixes T3; next failure is T8 STOP.",
   "clock-stretching: wait states advance on `tick && scl_i` (lines 158, 162, 189) with a free-running tick; STOP SDA rises 2 cycles after SCL. Patched (reload pcnt while waiting for scl_i): passes all tests."),
('wave',0):('prescaler-or-timer',DE,'patched',"Free-running down-counter prescaler (lines 146-149) loaded with reset PRER 0xFFFF and never restarted on a PRER write or a command: first command starts after ~65536 cycles and its first phase is cut short (sda_o changes 3 cycles before SCL rises). Reloading pcnt while in S_IDLE/S_HOLD: passes all tests.",None),
('prose',14):('read-data-path',DE,'patched',"RXR is loaded from the shift register only in the no-STOP completion branch (line 252); a read with STO never updates RXR, so the last byte reads the previous value. Loading RXR at the end of the ninth bit regardless of STO: passes all tests.",None),
('wave',7):('read-data-path',DE,'patched',"RXR is loaded only in the no-STOP branch of S_EOB (line 198); a read with STO never updates RXR. Loading RXR in S_EOB regardless of STO: passes all tests.",None),
('wave',18):('read-data-path',DE,'patched',"During the eight data bits of a read the core does not release SDA: S_BIT drives sda_o = txr[~bitn] unconditionally (line 69), so the stale TXR (the address byte 0xA3) is ANDed onto the slave's data (0x3C & 0xA3 = 0x20). Driving 1 when do_rd: passes all tests.",None),
('prose',3):('command-sequencing',DE,'patched',"STOP generation: in S_STOP sda_o = q[1] is the same as scl_o = q[1] (lines 73-74), so SDA is released in the same cycle as SCL instead of one phase later; no valid STOP. Changing to sda_o = (q == 3): passes all tests.",None),
('table',3):('command-sequencing',DE,'patched',"No bus-held state: S_IDLE drives scl_n = 1 unconditionally (lines 70, 90), so SCL is released after every command without STO. Adding a 'held' flag that keeps scl_o low in idle after a command without STOP: passes all tests.",None),
('table',5):('command-sequencing',DE,'patched',"The phase sequencer is guarded by in_cmd (line 193), and in_cmd (lines 52-53, written for the arbitration rule) omits S_STOP, so the FSM never advances once it enters S_STOP: a command with STO hangs with TIP=1 and IF never set. Guard changed to in_cmd || st == S_STOP: passes all tests.",None),
('prose',15):('other',DE,'patched',"SCL generation: scl_o is a register that is set high in S_BLB but never driven low again at the end of the bit (S_BHB, lines 217-226, has no scl_o <= 0), so SCL stays high after the first bit and every SDA change becomes a START/STOP; the core sees a foreign STOP and sets AL (SR=0x21). Adding scl_o <= 0 in S_BHB fixes T3; next failure is T4 RXR byte 1.",
   "ack-polarity: bitval = cmd_rd ? ~cmd_ack : 1 (line 63) sends NACK for ACK=0. With both patched: passes all tests."),
('prose',11):('bus-interface',DE,'patched',"ack_o is never driven: the acknowledge is kept in an internal register ack_q (lines 37, 125, 134-135) with no assignment to the ack_o port. Adding assign ack_o = ack_q fixes T1; next failure is T4 RXR byte 1.",
   "ack-polarity: pat_sda = ~c_ack in S_RACK (line 76) sends NACK for ACK=0. With both patched: passes all tests."),
('wave',17):('arbitration',DE,'patched',"Arbitration check ignores the bit value: drive_one = cmd_wr for every data bit (line 47), so sending a 0 (core itself pulls SDA low, sda_i=0) is treated as arbitration lost on the first 0 bit of the address; AL is set and the lines are released (SR=0x21). Changing to cmd_wr & sh[7]: passes all tests.",None),
('table',0):('syntax-or-undeclared',DE,'patched',"References an undeclared identifier `busy_update_dummy_guard_unused_placeholder_never_true` in a leftover dead `if` (lines 165-167). Replacing the condition with 1'b0: passes all tests.",None),
}
rows=[]
for l in open('runs/final/all_results.jsonl'):
    r=json.loads(l)
    if r['model']=='claude-haiku-5-5' and r['problem']=='i2c_master' and not r['pass_primary'] and r['source_run'].startswith('haiku_fmt2_'):
        c,v,conf,rc,lat=L.pop((r['format'],r['sample']))
        rows.append(dict(source_run=r['source_run'],sample=r['sample'],format=r['format'],category=c,verdict=v,confidence=conf,root_cause=rc+' ['+r['design_path'].split('/')[-1]+']',latent_second_defect=lat))
assert not L, L
open(S+'/labels.jsonl','w').write(''.join(json.dumps(x)+'\n' for x in rows))
from collections import Counter
c=Counter((x['category'],x['format']) for x in rows)
for cat in sorted({k[0] for k in c}): print(cat,[c[(cat,f)] for f in ('prose','table','wave','combined')])
print(len(rows))

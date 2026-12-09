import json,collections
S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_rest'
rows=json.load(open(S+'/rows.json'))
DE='design_error'
T5="CPHA=1 back-to-back hand-over: at the last trailing sck_o edge of a byte, when the write FIFO is not empty, the design loads the next byte and drives its bit 7 onto mosi_o in the same clk cycle (%s), so the slave samples the next byte's MSB instead of bit 0 (0xC1 -> 0xC0). Patched to defer the load of mosi_o to the next leading edge when CPHA=1; passes all tests."
U9="RX stays busy for the full 64-cycle stop bit (%s: returns to idle only at count 63 of bit 9) so with a 63-cycle back-to-back sender it loses ~10 cycles per frame and misses the 4th start bit. Patched to go idle at the stop-bit sample point (count 31 of bit 9); passes all tests."
A1E="Address compare uses 7'h1E instead of 7'h3C (%s): 0x3C treated as the 8-bit address byte and halved, so the address byte 0x78 is never acknowledged. Patched constant to 7'h3C; passes all tests."
L={
'h_i2c_slave_combined_s5':('bit-or-byte-framing',DE,'The SCL falling edge that follows START is counted as a bit: start_ev sets bitcnt=0 (l.106) and the fall_ev branch (l.130-131) increments it before any data bit, so the address compare at l.117-118 happens one bit early on 6 received bits and fails. Patched to skip the first falling edge after START; passes all tests.',None),
'h_i2c_slave_prose_s3':('ack-polarity',DE,"ACK polarity inverted at l.152: sda_o <= ~(addr_phase & ~match) evaluates to 1 (released) for a matching address and for every data byte, so nothing is ever acknowledged. Patched to sda_o <= (addr_phase & ~match); passes all tests.",None),
'h_i2c_slave_prose_s16':('pointer-or-register-map',DE,"In a read transfer the pointer is incremented only when the master ACKs (l.197-199); the last (NAKed) byte does not advance it, so the next read repeats the same register (T6 reads reg2 instead of reg3). Patched to increment on NAK too (l.200-201); passes all tests.",None),
'h_i2c_slave_table_s18':('address-notation',DE,A1E%'l.143, {sh[6:0]} == 7\'h1E',None),
'h_i2c_slave_wave_s1':('ack-polarity',DE,"ACK polarity inverted at l.142: sda_o <= ~(is_addr & (sr[7:1] != 7'h3C)) releases the line (1) on an address match and on every data byte. Patched by removing the inversion; passes all tests.",None),
'h_i2c_slave_wave_s15':('bit-or-byte-framing',DE,"Bit counter never advances from 8 to 9: l.111 only counts scl_rise while cnt<8, so the falling edge that ends the ACK pulse takes the cnt==8 branch again (l.115-142), stores the address byte 0x78 as the pointer, keeps sda_o low and the receiver is stuck; the cnt==9 release branch (l.143) is unreachable. Patched to count the 9th rising edge; passes all tests.",None),
'h_spi_master_combined_s3':('clock-or-baud-timing',DE,"rate is declared 2 bits wide (l.19 'logic [1:0] icnt, rate;') but assigned the 4-bit {sper[1:0], spcr[1:0]} (l.26), so ESPR is truncated away and code 0100 selects the code-00 half period of 1 clk. Patched to logic [3:0] rate; passes all tests.",None),
'h_spi_master_combined_s4':('back-to-back-transfer',DE,T5%'l.168-171',None),
'h_spi_master_combined_s6':('back-to-back-transfer',DE,T5%'l.198-199',None),
'h_spi_master_combined_s10':('back-to-back-transfer',DE,T5%'l.188-191',None),
'h_spi_master_combined_s17':('back-to-back-transfer',DE,T5%'l.202-204',None),
'h_spi_master_prose_s6':('back-to-back-transfer',DE,T5%'l.231-233, new_byte asserted with the last tick',None),
'h_spi_master_prose_s10':('back-to-back-transfer',DE,T5%'l.235-237',None),
'h_spi_master_prose_s17':('fifo-or-status-flags',DE,"An extra holding register 'pend' prefetches the next byte out of the write FIFO while a transfer is still running (l.146-150), so 1 byte in transfer + 1 in pend + 3 in the FIFO: after 5 writes WFFULL is still 0 (T7) - the write FIFO is effectively 5 deep. Patched to prefetch only in S_IDLE; passes all tests.",None),
'h_spi_master_table_s1':('back-to-back-transfer',DE,T5%'l.269-273, start_new with the last edge',None),
'h_spi_master_table_s3':('bit-or-byte-framing',DE,"CPHA=0 start loads sh_tx with the unshifted byte while also driving bit 7 on mosi_o (l.174-175); the first trailing edge then outputs sh_tx[7] again (l.191), so bit 7 is sent twice and bit 0 is lost (0xA6 -> 0xD3). Patched to preload the shift register shifted by one when CPHA=0; passes all tests.",None),
'h_spi_master_table_s15':('back-to-back-transfer',DE,T5%'l.208-214, load overrides at the last edge',None),
'h_spi_master_wave_s6':('pointer-or-register-map',DE,"SPER reserved bits 5:2 are not stored: only espr_q and icnt_q exist (l.185-186) and the read mux returns {icnt_q, 4'b0000, espr_q} (l.168), so 0xA5 reads back 0x81. Patched by adding a 4-bit register; passes all tests.",None),
'h_spi_master_wave_s13':('syntax-or-undeclared',DE,"Placeholder left in the code: the reset branch contains a call to a non-existent task 'sck_r_dummy_reset();' (l.172) where 'sck_r <= 1'b0;' belongs, and sck_r itself is never declared (used l.215-267). Single code block, no self-correction. Patched with 'logic sck_r;' and the reset assignment; the rest of the design passes all tests.",None),
'h_spi_master_wave_s19':('pointer-or-register-map',DE,"SPER fields swapped: rate uses sper[7:6] as ESPR (l.43) and the SPIF block counter compares against sper[1:0] as ICNT (l.193), i.e. the bit-0-first register layout of Diagram 3 was read MSB-first. Code 0100 therefore selects period 2. Patched both selects; passes all tests.",None),
'h_uart_fifo_combined_s10':('back-to-back-transfer',DE,U9%'l.132-135',None),
'h_uart_fifo_prose_s15':('back-to-back-transfer',DE,U9%'l.132-135',None),
'h_uart_fifo_table_s1':('back-to-back-transfer',DE,U9%'l.140-142',None),
'h_uart_fifo_table_s6':('back-to-back-transfer',DE,U9%'l.154-156',None),
'h_uart_fifo_wave_s5':('bit-or-byte-framing',DE,"TX shift register is refilled with 0 (l.79 tsh <= {1'b0, tsh[7:1]}) and the stop-bit slot also outputs tsh[0] (l.77-78, tbit 8->9), so the stop bit is driven 0. Patched to shift in 1.","After the TX fix it fails T9 'bit period 63, byte 3' with the full-stop-bit RX busy bug (l.130-133: idle only at count 63 of bit 9); with both patched it passes all tests."),
'h_uart_fifo_wave_s7':('back-to-back-transfer',DE,U9%'l.158-160; the FIFO push (rx_done, l.114) is also at count 63',None),
'h_uart_fifo_wave_s9':('back-to-back-transfer',DE,U9%'l.134-138',None),
'h_uart_fifo_wave_s15':('back-to-back-transfer',DE,U9%'l.129-132',None),
'h_uart_fifo_wave_s18':('fifo-or-status-flags',DE,"rx_push (l.106) has no FIFO-full guard: a frame received with 4 bytes stored overwrites an entry and rx_cnt counts to 5 and 6 (l.141), so rts_o = (rx_cnt == 4) drops to 0 (T8). Patched by adding && (rx_cnt != 3'd4); passes all tests.",None),
's_i2c_slave_combined_c2s3':('address-notation',DE,A1E%'l.141',None),
's_i2c_slave_prose_c0s3':('address-notation',DE,A1E%'l.135',None),
's_i2c_slave_prose_c1s2':('address-notation',DE,A1E%"l.119 of the scored .lastblock.sv; the row's compile error 'tx_load_dummy' is from the first code block, which the model itself retracted ('I used a placeholder call tx_load_dummy() that does not exist. Corrected full design below'); the scored last block compiles and fails T2 address not acknowledged",None),
's_i2c_slave_prose_c1s3':('address-notation',DE,A1E%"l.136, commented '// 0x3C'",None),
's_i2c_slave_prose_c2s4':('address-notation',DE,A1E%"l.150, commented '// 0x3C'",None),
's_i2c_slave_prose_c3s0':('address-notation',DE,A1E%'l.139',None),
's_i2c_slave_prose_c3s4':('address-notation',DE,A1E%'l.127',None),
's_i2c_slave_table_c0s3':('address-notation',DE,A1E%'l.134',None),
's_i2c_slave_wave_c3s3':('bit-or-byte-framing',DE,"State advances ST_ADDR -> ST_WPTR at the falling edge that starts the address ACK (l.118), but the end-of-ACK branch (bitcnt==9, l.146-160) only handles ST_WDATA and ST_TX: in ST_WPTR sda_o is never released and bitcnt is never reset to 0, so the pointer byte and all data bytes are never received (line held low looks like ACK; reg0_o stays 0x00). Patched to treat ST_WPTR like ST_WDATA at l.147; passes all tests.",None),
}
assert set(L)=={r['name'] for r in rows},(set(L)^{r['name'] for r in rows})
with open(S+'/labels.jsonl','w') as f:
    for r in rows:
        c,v,rc,lat=L[r['name']]
        f.write(json.dumps(dict(model=r['model'],problem=r['problem'],source_run=r['source_run'],sample=r['sample'],format=r['format'],category=c,verdict=v,confidence='patched',root_cause=rc,latent_second_defect=lat))+'\n')
tab=collections.Counter()
for r in rows:
    tab[(r['model'].split('-')[1],r['problem'],L[r['name']][0],r['format'])]+=1
for k in sorted(tab): print(k,tab[k])

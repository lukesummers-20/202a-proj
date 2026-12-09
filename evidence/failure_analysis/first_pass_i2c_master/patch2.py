S="/private/tmp/claude-501/s/295853787553/scratchpad/rca_i2cm/"
def p(src, subs, out):
    t=open(S+src+".sv").read()
    for a,b in subs:
        assert t.count(a)==1, (src,a,t.count(a))
        t=t.replace(a,b)
    open(S+out+".sv","w").write(t)
p("h_combined_2_ren",[("""                if (bitcnt == 4'd8) begin
                  if (cr_sto) begin""","""                if (bitcnt == 4'd8) begin
                  if (cr_rd) rxr <= sh;
                  if (cr_sto) begin""")],"h_combined_2_fix2")
p("h_table_1_fix",[("idle_scl <= ~fin_stop;","idle_scl <= fin_stop;")],"h_table_1_fix2")
p("h_combined_1_fix",[("sda_pat = (q == 3'd0) | (q == 3'd4);","sda_pat = (q == 3'd4);")],"h_combined_1_fix2")
p("h_prose_0_fix",[("if ((st == S_START || st == S_BYTE) && q == 3'd1)","if ((st == S_START || st == S_BYTE || st == S_STOP) && q == 3'd1)")],"h_prose_0_fix2")
p("h_wave_6_fix",[("S_SCL1, S_D1:   go = tick & scl_i;","S_SCL1, S_D1, S_STO1:   go = tick & scl_i;")],"h_wave_6_fix2")

import sys,re
S="/private/tmp/claude-501/s/295853787553/scratchpad/rca_i2cm/"
def p(name, subs, out=None):
    t=open(S+name+".sv").read()
    for a,b in subs:
        assert t.count(a)==1, (name,a,t.count(a))
        t=t.replace(a,b)
    open(S+(out or name+"_fix")+".sv","w").write(t)
p("h_prose_0",[("""                  iflag <= 1'b1;
                  tip   <= 1'b0;
                  if (c_sto) st <= S_STOP;
                  else       st <= S_IDLE;""","""                  if (c_sto) st <= S_STOP;
                  else begin st <= S_IDLE; iflag <= 1'b1; tip <= 1'b0; end""")])
p("h_wave_6",[("""                tip_q <= 1'b0;
                if_q  <= 1'b1;
                if (c_sto)
                  st <= S_STO0;
                else
                  st <= S_HOLD;""","""                if (c_sto)
                  st <= S_STO0;
                else begin
                  st <= S_HOLD; tip_q <= 1'b0; if_q <= 1'b1; end""")])
p("h_prose_3",[("""      default: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end""","""      default: begin
        scl_n = !bus_held;
        sda_n = 1'b1;
      end""")])
p("h_prose_4",[("""                  st <= S_START;
                else if (dat_i[5] || dat_i[4])""","""                  begin st <= S_START; q <= scl_r ? 2'd1 : 2'd0; end
                else if (dat_i[5] || dat_i[4])""")])
p("h_table_7",[("""                                st <= ST_START;
                            end else if (c_rd | c_wr) begin""","""                                st <= ST_START; q <= (st == ST_HOLD) ? 2'd0 : 2'd1;
                            end else if (c_rd | c_wr) begin""")])
p("h_prose_7",[("""                  iflag <= 1'b1;
                end
              endcase
            end
          end""","""                  iflag <= 1'b1;
                end
              endcase
            end else cnt <= cnt + 17'd1;
          end""")])
p("h_table_1",[("""            endcase
          end
        end
      end
    end
  end""","""            endcase
          end
        end else if (!pause) cnt <= cnt + 16'd1;
      end
    end
  end""")])
p("h_table_3",[("""                pend    <= 1'b1;
""","""                pend    <= 1'b1; cnt <= prer;
""")])
p("h_table_2",[("  logic        access, accept, busy_st, hi_st, cnt_en, last, adv;","  logic        access, accept, busy_st, hi_st, cnt_en, last, adv; logic [16:0] pcnt;"),
 ("  logic [15:0] pcnt;\n",""),("assign last     = (pcnt == prer);","assign last     = (pcnt == {prer,1'b1});"),("pcnt <= pcnt + 16'd1;","pcnt <= pcnt + 17'd1;")])
p("h_table_6",[("cnt      <= (tick || st == S_IDLE || st == S_WAIT) ? 16'd0","cnt      <= (tick || st == S_IDLE || st == S_WAIT || (scl_o & ~scl_i)) ? 16'd0")])
p("h_wave_3",[("                end else if (cnt != 16'd0) begin","                end else if (qc == 2'd1 && !scl_i) begin cnt <= prer;\n                end else if (cnt != 16'd0) begin")])
p("h_wave_4",[("cnt   <= (st == S_IDLE || st == S_HOLD || tick) ? 16'd0","cnt   <= (st == S_IDLE || st == S_HOLD || tick || (scl_o & ~scl_i)) ? 16'd0")])
p("h_combined_1",[("          end else if (adv) begin\n            q <= q + 3'd1;","          end else if (adv && at_end) begin\n            q <= q + 3'd1;")])
p("s_wave_2",[("""                                if (!c_sto) begin
                                    if_r <= 1'b1;
                                    tip  <= 1'b0;
                                    if (c_rd) rxr <= rsh;
                                end""","""                                if (!c_sto) begin
                                    if (c_rd) rxr <= rsh;
                                end"""),("""                                end else begin
                                    state <= S_HELD;
                                end
                            end else begin
                                bitcnt <= bitcnt + 4'd1;""","""                                end else begin
                                    state <= S_HELD; if_r <= 1'b1; tip <= 1'b0;
                                end
                            end else begin
                                bitcnt <= bitcnt + 4'd1;""")])

module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  // Each bus phase (quarter of an SCL period) lasts P = PRER+1 clk cycles.
  // A phase with scl released only advances while scl_i is high (clock stretching).
  typedef enum logic [3:0] {
    IDLE, S0, S1, S2, S3,      // START: S0 low/sda hi, S1 scl hi, S2 sda fall, S3 scl low
    B0, B1, B2, B3,            // data bit: B0 low, B1 high, B2 high sample, B3 low
    K0, K1, K2, K3,            // ack bit:  same pattern
    T0, T1, T2                 // STOP: T0 low/sda lo, T1 scl hi, T2 sda rise
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, sh;
  logic        rxack, busy, al, tip, ifl, hold;
  logic [15:0] cnt;
  logic [2:0]  bitcnt;
  logic        c_rd, c_sto, c_ack;
  logic        prev_scl, prev_sda;
  logic        scl_ctl, sda_ctl;

  logic acc, cmd_acc, tick, done, t_state;
  logic stop_cond, start_cond;
  logic lost, lost_stop, lost_w, lost_r;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign cmd_acc  = acc & we_i & (adr_i == 3'd4) & en &
                    (dat_i[6] | dat_i[5] | dat_i[4]);
  assign scl_o    = scl_ctl;
  assign sda_o    = sda_ctl;
  assign tick     = ~scl_ctl | scl_i;
  assign done     = tick & (cnt == prer);
  assign t_state  = (st == T0) | (st == T1) | (st == T2);
  assign stop_cond  = prev_scl & scl_i & ~prev_sda & sda_i;
  assign start_cond = prev_scl & scl_i & prev_sda & ~sda_i;

  assign lost_stop = (st != IDLE) & ~t_state & stop_cond;
  assign lost_w    = (st == B2) & done & ~c_rd & sh[7] & ~sda_i;
  assign lost_r    = (st == K2) & done & c_rd & c_ack & ~sda_i;
  assign lost      = lost_stop | lost_w | lost_r;

  always_comb begin
    scl_ctl = 1'b1;
    sda_ctl = 1'b1;
    case (st)
      IDLE: begin scl_ctl = ~hold; sda_ctl = 1'b1; end
      S0:   begin scl_ctl = 1'b0; sda_ctl = 1'b1; end
      S1:   begin scl_ctl = 1'b1; sda_ctl = 1'b1; end
      S2:   begin scl_ctl = 1'b1; sda_ctl = 1'b0; end
      S3:   begin scl_ctl = 1'b0; sda_ctl = 1'b0; end
      B0:   begin scl_ctl = 1'b0; sda_ctl = c_rd | sh[7]; end
      B1:   begin scl_ctl = 1'b1; sda_ctl = c_rd | sh[7]; end
      B2:   begin scl_ctl = 1'b1; sda_ctl = c_rd | sh[7]; end
      B3:   begin scl_ctl = 1'b0; sda_ctl = c_rd | sh[7]; end
      K0:   begin scl_ctl = 1'b0; sda_ctl = c_rd ? c_ack : 1'b1; end
      K1:   begin scl_ctl = 1'b1; sda_ctl = c_rd ? c_ack : 1'b1; end
      K2:   begin scl_ctl = 1'b1; sda_ctl = c_rd ? c_ack : 1'b1; end
      K3:   begin scl_ctl = 1'b0; sda_ctl = c_rd ? c_ack : 1'b1; end
      T0:   begin scl_ctl = 1'b0; sda_ctl = 1'b0; end
      T1:   begin scl_ctl = 1'b1; sda_ctl = 1'b0; end
      T2:   begin scl_ctl = 1'b1; sda_ctl = 1'b1; end
      default: begin scl_ctl = 1'b1; sda_ctl = 1'b1; end
    endcase
  end

  always_comb begin
    inta_o = ifl & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= IDLE;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      ifl      <= 1'b0;
      hold     <= 1'b0;
      cnt      <= 16'd0;
      bitcnt   <= 3'd0;
      c_rd     <= 1'b0;
      c_sto    <= 1'b0;
      c_ack    <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      if (start_cond)
        busy <= 1'b1;
      else if (stop_cond)
        busy <= 1'b0;

      // register access
      if (acc) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= {en, ien, 6'b0};
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= {rxack, busy, al, 3'b0, tip, ifl};
          default: dat_o <= 8'h00;
        endcase
      end

      if (acc & we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: begin
            if (dat_i[0]) ifl <= 1'b0;   // IACK; FSM assignments below take priority
          end
          default: ;
        endcase
      end

      // command sequencer
      if (lost) begin
        st   <= IDLE;
        cnt  <= 16'd0;
        hold <= 1'b0;
        al   <= 1'b1;
        ifl  <= 1'b1;
        tip  <= 1'b0;
      end else if (cmd_acc) begin
        tip   <= dat_i[5] | dat_i[4];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_ack <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        sh     <= txr;
        bitcnt <= 3'd0;
        cnt    <= 16'd0;
        if (dat_i[7])
          st <= hold ? S0 : S1;
        else if (dat_i[5] | dat_i[4])
          st <= B0;
        else
          st <= T0;
      end else if (st != IDLE) begin
        if (tick) cnt <= cnt + 16'd1;
        if (done) begin
          cnt <= 16'd0;
          case (st)
            S0: st <= S1;
            S1: st <= S2;
            S2: st <= S3;
            S3: begin
              st     <= B0;
              bitcnt <= 3'd0;
            end
            B0: st <= B1;
            B1: st <= B2;
            B2: begin
              if (c_rd) sh <= {sh[6:0], sda_i};
              else      sh <= {sh[6:0], 1'b0};
              st <= B3;
            end
            B3: begin
              if (bitcnt == 3'd7) begin
                st <= K0;
                if (c_rd) rxr <= sh;
              end else begin
                st     <= B0;
                bitcnt <= bitcnt + 3'd1;
              end
            end
            K0: st <= K1;
            K1: st <= K2;
            K2: begin
              if (!c_rd) rxack <= sda_i;
              st <= K3;
            end
            K3: begin
              if (c_sto) begin
                st <= T0;
              end else begin
                st   <= IDLE;
                hold <= 1'b1;
                ifl  <= 1'b1;
                tip  <= 1'b0;
              end
            end
            T0: st <= T1;
            T1: st <= T2;
            T2: begin
              st   <= IDLE;
              hold <= 1'b0;
              ifl  <= 1'b1;
              tip  <= 1'b0;
            end
            default: st <= IDLE;
          endcase
        end
      end
    end
  end

endmodule

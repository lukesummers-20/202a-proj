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

  typedef enum logic [3:0] {
    S_IDLE,
    S_HOLD,
    S_STA_A,
    S_STA_B,
    S_STA_C,
    S_STA_D,
    S_LO0,
    S_LO1,
    S_HI0,
    S_HI1,
    S_STO_A,
    S_STO_B
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic [7:0]  dat_r;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  bitcnt;
  logic        byte_done;
  logic        dv;
  logic        rxack_r;
  logic        iflag;
  logic        tip;
  logic        al;
  logic        busy;
  logic        sda_q;
  logic        scl_q;
  logic        tick;
  logic        acc;
  logic        cmd_ok;
  logic        bus_start;
  logic        bus_stop;
  logic        rel1;
  logic        al_now;
  logic        stop_ext;
  logic        lo1_dv;
  logic [7:0]  rd_mux;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign tick      = (cnt == prer);
  assign bus_start = scl_i & scl_q & ~sda_i & sda_q;
  assign bus_stop  = scl_i & scl_q & sda_i & ~sda_q;
  assign cmd_ok    = acc & we_i & (adr_i == 3'd4) & ctr[7] &
                     (dat_i[4] | dat_i[5] | dat_i[6]);

  // bit value presented on entry to a low phase that starts a bit slot
  assign lo1_dv = (bitcnt == 4'd8) ? (~c_rd | c_ack) : (~c_wr | shreg[7]);

  // core is releasing sda_o to send a 1 where arbitration is relevant
  assign rel1 = dv & ((c_wr & (bitcnt < 4'd8)) | (c_rd & (bitcnt == 4'd8) & c_ack));

  assign al_now   = (st == S_HI0 || st == S_HI1) & scl_i & rel1 & ~sda_i;
  assign stop_ext = bus_stop & (st != S_IDLE) & (st != S_HOLD) &
                    (st != S_STO_A) & (st != S_STO_B);

  assign inta_o = iflag & ctr[6];

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = ctr;
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack_r, busy, al, 3'b000, tip, iflag};
      default: rd_mux = 8'h00;
    endcase
  end

  always_comb begin
    dat_o = dat_r;
  end

  always_comb begin
    case (st)
      S_IDLE:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_STA_A: begin scl_o = 1'b0; sda_o = 1'b1; end
      S_STA_B: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_STA_C: begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STA_D: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_LO0:   begin scl_o = 1'b0; sda_o = dv;    end
      S_LO1:   begin scl_o = 1'b0; sda_o = dv;    end
      S_HI0:   begin scl_o = 1'b1; sda_o = dv;    end
      S_HI1:   begin scl_o = 1'b1; sda_o = dv;    end
      S_STO_A: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STO_B: begin scl_o = 1'b1; sda_o = 1'b0; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st        <= S_IDLE;
      prer      <= 16'hFFFF;
      ctr       <= 8'h00;
      txr       <= 8'h00;
      rxr       <= 8'h00;
      shreg     <= 8'h00;
      dat_r     <= 8'h00;
      c_sta     <= 1'b0;
      c_sto     <= 1'b0;
      c_rd      <= 1'b0;
      c_wr      <= 1'b0;
      c_ack     <= 1'b0;
      bitcnt    <= 4'd0;
      byte_done <= 1'b0;
      dv        <= 1'b1;
      rxack_r   <= 1'b0;
      iflag     <= 1'b0;
      tip       <= 1'b0;
      al        <= 1'b0;
      busy      <= 1'b0;
      sda_q     <= 1'b1;
      scl_q     <= 1'b1;
      cnt       <= 16'd0;
      ack_o     <= 1'b0;
    end else begin
      sda_q <= sda_i;
      scl_q <= scl_i;
      ack_o <= acc;
      cnt   <= (st == S_IDLE || st == S_HOLD || tick || (scl_o & ~scl_i)) ? 16'd0 : cnt + 16'd1;

      if (acc) dat_r <= rd_mux;

      // register writes from the bus
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= dat_i;
          3'd3: txr        <= dat_i;
          3'd4: if (dat_i[0]) iflag <= 1'b0;   // IACK
          default: ;
        endcase
      end

      if (cmd_ok && dat_i[7]) al <= 1'b0;

      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      // bit engine
      if (al_now || stop_ext) begin
        st    <= S_IDLE;
        al    <= 1'b1;
        tip   <= 1'b0;
        iflag <= 1'b1;
      end else begin
        case (st)
          S_IDLE, S_HOLD: begin
            if (cmd_ok) begin
              tip       <= 1'b1;
              c_sta     <= dat_i[7];
              c_sto     <= dat_i[6];
              c_rd      <= dat_i[5];
              c_wr      <= dat_i[4];
              c_ack     <= dat_i[3];
              bitcnt    <= 4'd0;
              byte_done <= 1'b0;
              shreg     <= txr;
              if (dat_i[7] && st == S_IDLE) st <= S_STA_B;
              else                          st <= S_STA_A;
            end
          end

          S_STA_A: begin
            if (tick) begin
              if (c_sta) begin
                st <= S_STA_B;
              end else if (c_wr | c_rd) begin
                st   <= S_LO1;
                dv   <= lo1_dv;
                shreg <= {shreg[6:0], 1'b0};
              end else begin
                st <= S_STO_A;
              end
            end
          end

          S_STA_B: begin
            if (tick && scl_i) st <= S_STA_C;
          end

          S_STA_C: begin
            if (tick) st <= S_STA_D;
          end

          S_STA_D: begin
            if (tick) begin
              st    <= S_LO1;
              dv    <= lo1_dv;
              shreg <= {shreg[6:0], 1'b0};
            end
          end

          S_LO0: begin
            if (tick) begin
              if (byte_done) begin
                if (c_sto) begin
                  st <= S_STO_A;
                end else begin
                  st    <= S_HOLD;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                end
              end else begin
                st    <= S_LO1;
                dv    <= lo1_dv;
                shreg <= {shreg[6:0], 1'b0};
              end
            end
          end

          S_LO1: begin
            if (tick) st <= S_HI0;
          end

          S_HI0: begin
            if (tick && scl_i) st <= S_HI1;
          end

          S_HI1: begin
            if (tick) begin
              st     <= S_LO0;
              bitcnt <= bitcnt + 4'd1;
              if (bitcnt == 4'd8) begin
                byte_done <= 1'b1;
                if (c_wr) rxack_r <= sda_i;
              end else if (c_rd) begin
                rxr <= {rxr[6:0], sda_i};
              end
            end
          end

          S_STO_A: begin
            if (tick) st <= S_STO_B;
          end

          S_STO_B: begin
            if (tick && scl_i) begin
              st    <= S_IDLE;
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule

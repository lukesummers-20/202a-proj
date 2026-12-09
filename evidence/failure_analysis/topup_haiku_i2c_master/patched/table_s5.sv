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

  typedef enum logic [2:0] {
    S_IDLE, S_HOLD, S_START, S_STOP, S_WBIT, S_WACK, S_RBIT, S_RACK
  } state_t;

  state_t st;

  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        iflag;
  logic        c_sto, c_rd, c_wr, c_ack;
  logic [1:0]  q;
  logic [15:0] cnt;
  logic [2:0]  bitcnt;
  logic        scl_prev, sda_prev;
  logic        scl_n, sda_n;
  logic [7:0]  rmux;

  // derived combinational signals
  logic en, acc, cmd_go, tick, start_cond, stop_cond, in_cmd, al_evt;

  always_comb begin
    en         = ctr[7];
    acc        = cyc_i & stb_i & ~ack_o;
    cmd_go     = acc & we_i & (adr_i == 3'd4) & en & (dat_i[6] | dat_i[5] | dat_i[4]);
    tick       = (cnt == prer);
    start_cond = scl_i & scl_prev & ~sda_i & sda_prev;
    stop_cond  = scl_i & scl_prev & sda_i & ~sda_prev;
    in_cmd     = (st == S_START) || (st == S_WBIT) || (st == S_WACK) ||
                 (st == S_RBIT) || (st == S_RACK);
    al_evt     = (in_cmd && stop_cond) ||
                 ((st == S_WBIT || st == S_RACK) && (q == 2'd2) && sda_o && !sda_i);
  end

  // read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rmux = prer[7:0];
      3'd1:    rmux = prer[15:8];
      3'd2:    rmux = ctr;
      3'd3:    rmux = rxr;
      3'd4:    rmux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rmux = 8'h00;
    endcase
  end

  // interrupt output
  always_comb begin
    inta_o = iflag & ctr[6];
  end

  // next values of the bus output lines (registered into scl_o / sda_o)
  always_comb begin
    scl_n = 1'b1;
    sda_n = sda_o;
    case (st)
      S_IDLE: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
      S_HOLD: begin
        scl_n = 1'b0;
        sda_n = sda_o;
      end
      S_START: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = (q == 2'd0) || (q == 2'd1);
      end
      S_STOP: begin
        scl_n = (q != 2'd0);
        sda_n = (q == 2'd2) || (q == 2'd3);
      end
      S_WBIT: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = shreg[7];
      end
      S_WACK, S_RBIT: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = 1'b1;
      end
      S_RACK: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = c_ack;
      end
      default: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
    endcase
  end

  always_ff @(posedge clk) begin
    scl_prev <= scl_i;
    sda_prev <= sda_i;

    if (rst) begin
      st      <= S_IDLE;
      prer    <= 16'hFFFF;
      ctr     <= 8'h00;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shreg   <= 8'h00;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      iflag   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      q       <= 2'd0;
      cnt     <= 16'd0;
      bitcnt  <= 3'd0;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      // bus interface
      ack_o <= acc;
      if (acc) dat_o <= rmux;

      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          default: ;
        endcase
      end

      // IACK clear (may be combined with a command; command completion below wins)
      if (acc && we_i && (adr_i == 3'd4) && dat_i[0]) iflag <= 1'b0;

      // bus-level status
      if (start_cond) busy <= 1'b1;
      else if (stop_cond) busy <= 1'b0;

      // line outputs
      scl_o <= scl_n;
      sda_o <= sda_n;

      if (al_evt) begin
        // arbitration lost: release lines, abandon command
        al    <= 1'b1;
        iflag <= 1'b1;
        tip   <= 1'b0;
        st    <= S_IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        q     <= 2'd0;
        cnt   <= 16'd0;
      end else if (cmd_go) begin
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[5] | dat_i[4]) tip <= 1'b1;
        shreg  <= txr;
        bitcnt <= 3'd0;
        q      <= 2'd0;
        cnt    <= 16'd0;
        if (dat_i[7])      st <= S_START;
        else if (dat_i[4]) st <= S_WBIT;
        else if (dat_i[5]) st <= S_RBIT;
        else               st <= S_STOP;
      end else if (in_cmd || st == S_STOP) begin
        // sampling at the end of the high phase
        if (st == S_WACK && q == 2'd2 && tick) rxack <= sda_i;
        if (st == S_RBIT && q == 2'd2 && tick) shreg <= {shreg[6:0], sda_i};

        // quarter-phase sequencing; stretched high phase waits for scl_i
        if (!(q == 2'd1 && !scl_i)) begin
          if (!tick) begin
            cnt <= cnt + 16'd1;
          end else begin
            cnt <= 16'd0;
            q   <= q + 2'd1;
            if (q == 2'd3) begin
              case (st)
                S_START: begin
                  if (c_wr) begin
                    st <= S_WBIT;
                    bitcnt <= 3'd0;
                  end else if (c_rd) begin
                    st <= S_RBIT;
                    bitcnt <= 3'd0;
                  end else if (c_sto) begin
                    st <= S_STOP;
                  end else begin
                    st <= S_HOLD;
                    iflag <= 1'b1;
                    tip <= 1'b0;
                  end
                end
                S_WBIT: begin
                  shreg <= {shreg[6:0], 1'b0};
                  if (bitcnt == 3'd7) st <= S_WACK;
                  else bitcnt <= bitcnt + 3'd1;
                end
                S_WACK: begin
                  if (c_sto) begin
                    st <= S_STOP;
                  end else begin
                    st <= S_HOLD;
                    iflag <= 1'b1;
                    tip <= 1'b0;
                  end
                end
                S_RBIT: begin
                  if (bitcnt == 3'd7) st <= S_RACK;
                  else bitcnt <= bitcnt + 3'd1;
                end
                S_RACK: begin
                  rxr <= shreg;
                  if (c_sto) begin
                    st <= S_STOP;
                  end else begin
                    st <= S_HOLD;
                    iflag <= 1'b1;
                    tip <= 1'b0;
                  end
                end
                S_STOP: begin
                  st <= S_IDLE;
                  iflag <= 1'b1;
                  tip <= 1'b0;
                end
                default: st <= S_IDLE;
              endcase
            end
          end
        end
      end
    end
  end

endmodule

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

  typedef enum logic [2:0] {S_IDLE, S_START, S_STOP, S_WBIT, S_RBIT} state_t;

  state_t      st;
  logic [1:0]  q;
  logic [3:0]  bcnt;
  logic [7:0]  shreg, txr, rxr;
  logic [15:0] prer, cnt;
  logic [7:0]  ctr;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, iflag, held, sda_q;

  logic       access, cr_wr, cmd_acc, iack_wr;
  logic       adv, last_q, wval, nxt_w, bus_start, bus_stop, in_op, arb_lost;
  logic [7:0] rdmux;

  assign access    = cyc_i & stb_i & ~ack_o;
  assign cr_wr     = access & we_i & (adr_i == 3'd4);
  assign cmd_acc   = cr_wr & ctr[7] & (dat_i[6] | dat_i[5] | dat_i[4]);
  assign iack_wr   = cr_wr & dat_i[0];
  assign adv       = (cnt == 16'd0) && (q != 2'd1 || scl_i);
  assign last_q    = (st == S_STOP) ? (q == 2'd2) : (q == 2'd3);
  assign wval      = c_rd ? c_ack : shreg[7];
  assign nxt_w     = c_wr ? (bcnt < 4'd7) : (bcnt == 4'd7);
  assign bus_start = sda_q & ~sda_i & scl_i;
  assign bus_stop  = ~sda_q & sda_i & scl_i;
  assign in_op     = (st == S_START) || (st == S_WBIT) || (st == S_RBIT);
  assign arb_lost  = ((st == S_WBIT) && adv && (q == 2'd2) && wval && ~sda_i) ||
                     (in_op && bus_stop);

  always_comb begin
    case (adr_i)
      3'd0:    rdmux = prer[7:0];
      3'd1:    rdmux = prer[15:8];
      3'd2:    rdmux = ctr;
      3'd3:    rdmux = rxr;
      3'd4:    rdmux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rdmux = 8'h00;
    endcase
  end

  assign inta_o = iflag & ctr[6];

  // Bus line drive (combinational from registered state)
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      S_IDLE: begin
        scl_o = ~held;
        sda_o = 1'b1;
      end
      S_START: begin
        case (q)
          2'd0: begin scl_o = ~held; sda_o = 1'b1; end
          2'd1: begin scl_o = 1'b1;  sda_o = 1'b1; end
          2'd2: begin scl_o = 1'b1;  sda_o = 1'b0; end
          default: begin scl_o = 1'b0; sda_o = 1'b0; end
        endcase
      end
      S_STOP: begin
        case (q)
          2'd0: begin scl_o = 1'b0; sda_o = 1'b0; end
          2'd1: begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b1; sda_o = 1'b1; end
        endcase
      end
      S_WBIT: begin
        scl_o = (q == 2'd1) || (q == 2'd2);
        sda_o = wval;
      end
      S_RBIT: begin
        scl_o = (q == 2'd1) || (q == 2'd2);
        sda_o = 1'b1;
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer   <= 16'hFFFF;
      ctr    <= 8'h00;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      shreg  <= 8'h00;
      st     <= S_IDLE;
      q      <= 2'd0;
      bcnt   <= 4'd0;
      cnt    <= 16'd0;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      iflag  <= 1'b0;
      held   <= 1'b0;
      sda_q  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      sda_q <= sda_i;
      ack_o <= access;

      // Register bus accesses
      if (access) begin
        dat_o <= rdmux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b000000};
            3'd3: txr        <= dat_i;
            default: ;
          endcase
        end
      end

      // Interrupt flag clear by IACK write (completion events below override)
      if (iack_wr) iflag <= 1'b0;

      // Bus START/STOP tracking
      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      // Quarter-phase timer (P = prer + 1 cycles per quarter)
      if (st == S_IDLE)       cnt <= prer;
      else if (q == 2'd1 && !scl_i) cnt <= prer;
      else if (cnt != 16'd0)  cnt <= cnt - 16'd1;
      else if (q != 2'd1 || scl_i) cnt <= prer;

      if (arb_lost) begin
        st    <= S_IDLE;
        held  <= 1'b0;
        al    <= 1'b1;
        tip   <= 1'b0;
        iflag <= 1'b1;
        q     <= 2'd0;
      end else if (cmd_acc) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        shreg <= txr;
        bcnt  <= 4'd0;
        q     <= 2'd0;
        tip   <= dat_i[5] | dat_i[4];
        if (dat_i[7])
          st <= S_START;
        else if (dat_i[5] | dat_i[4])
          st <= dat_i[4] ? S_WBIT : S_RBIT;
        else
          st <= S_STOP;
      end else if (st != S_IDLE) begin
        if (adv) begin
          // Sample received data / acknowledge in quarter 2 (clock high)
          if (st == S_RBIT && q == 2'd2) begin
            if (c_rd) rxr   <= {rxr[6:0], sda_i};
            else      rxack <= sda_i;
          end

          if (!last_q) begin
            q <= q + 2'd1;
          end else begin
            q <= 2'd0;
            case (st)
              S_START: begin
                if (c_rd || c_wr) begin
                  bcnt <= 4'd0;
                  st   <= c_wr ? S_WBIT : S_RBIT;
                end else if (c_sto) begin
                  st   <= S_STOP;
                end else begin
                  st    <= S_IDLE;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                  held  <= 1'b1;
                end
              end
              S_STOP: begin
                st    <= S_IDLE;
                held  <= 1'b0;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
              S_WBIT, S_RBIT: begin
                if (st == S_WBIT && c_wr) shreg <= {shreg[6:0], 1'b0};
                if (bcnt == 4'd8) begin
                  if (c_sto) begin
                    st <= S_STOP;
                  end else begin
                    st    <= S_IDLE;
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                    held  <= 1'b1;
                  end
                end else begin
                  bcnt <= bcnt + 4'd1;
                  st   <= nxt_w ? S_WBIT : S_RBIT;
                end
              end
              default: st <= S_IDLE;
            endcase
          end
        end
      end
    end
  end

endmodule

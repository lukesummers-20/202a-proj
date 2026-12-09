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
    S_IDLE   = 4'd0,
    S_RS_L   = 4'd1,
    S_RS_H   = 4'd2,
    S_ST_H   = 4'd3,
    S_ST_L   = 4'd4,
    S_BIT_L  = 4'd5,
    S_BIT_H  = 4'd6,
    S_STO_L1 = 4'd7,
    S_STO_L0 = 4'd8,
    S_STO_H0 = 4'd9,
    S_STO_H1 = 4'd10
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        tip, al, iflag, rxack, busy, hold;
  logic [3:0]  bitcnt;
  logic [15:0] cnt;
  logic        scl_q, sda_q, sda_prev;

  logic acc, cmd_go, iack_wr;
  logic in_sto, bus_start, bus_stop;
  logic scl_n, sda_n, cond, adv, arb_lost, stop_seen;

  // ---------------- combinational control ----------------
  always_comb begin
    acc      = cyc_i & stb_i & ~ack_o;
    cmd_go   = acc & we_i & (adr_i == 3'd4) & en & (dat_i[6] | dat_i[5] | dat_i[4]);
    iack_wr  = acc & we_i & (adr_i == 3'd4) & dat_i[0];

    in_sto    = (st == S_STO_L1) || (st == S_STO_L0) || (st == S_STO_H0) || (st == S_STO_H1);
    bus_start = scl_i & ~sda_i & sda_prev;
    bus_stop  = scl_i & sda_i & ~sda_prev;

    // default: hold current outputs
    scl_n = scl_q;
    sda_n = sda_q;
    case (st)
      S_IDLE: begin
        if (hold) begin
          scl_n = 1'b0;
          sda_n = sda_q;
        end else begin
          scl_n = 1'b1;
          sda_n = 1'b1;
        end
      end
      S_RS_L:   begin scl_n = 1'b0; sda_n = 1'b1; end
      S_RS_H:   begin scl_n = 1'b1; sda_n = 1'b1; end
      S_ST_H:   begin scl_n = 1'b1; sda_n = 1'b0; end
      S_ST_L:   begin scl_n = 1'b0; sda_n = 1'b0; end
      S_BIT_L: begin
        scl_n = 1'b0;
        if (c_rd)
          sda_n = (bitcnt == 4'd8) ? c_ack : 1'b1;
        else
          sda_n = (bitcnt == 4'd8) ? 1'b1 : txr[3'd7 - bitcnt[2:0]];
      end
      S_BIT_H:  begin scl_n = 1'b1; end
      S_STO_L1: begin scl_n = 1'b0; sda_n = 1'b1; end
      S_STO_L0: begin scl_n = 1'b0; sda_n = 1'b0; end
      S_STO_H0: begin scl_n = 1'b1; sda_n = 1'b0; end
      S_STO_H1: begin scl_n = 1'b1; sda_n = 1'b1; end
      default:  begin scl_n = 1'b1; sda_n = 1'b1; end
    endcase

    // a line driven high by us only advances while the bus clock is actually high
    cond = ~scl_n | scl_i;
    adv  = cond & (cnt == (((st == S_BIT_L) || (st == S_BIT_H)) ? {prer[14:0], 1'b1} : prer));

    arb_lost  = tip & (st == S_BIT_H) & scl_i & sda_q & ~sda_i &
                ((c_wr & (bitcnt != 4'd8)) | (c_rd & (bitcnt == 4'd8) & c_ack));
    stop_seen = tip & ~in_sto & bus_stop;
  end

  assign scl_o  = scl_q;
  assign sda_o  = sda_q;
  always_comb inta_o = iflag & ien;

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      iflag    <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      hold     <= 1'b0;
      bitcnt   <= 4'd0;
      cnt      <= 16'd0;
      scl_q    <= 1'b1;
      sda_q    <= 1'b1;
      sda_prev <= 1'b1;
      st       <= S_IDLE;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      sda_prev <= sda_i;
      scl_q    <= scl_n;
      sda_q    <= sda_n;

      // bus condition tracking
      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // register bus access
      if (acc) begin
        case (adr_i)
          3'd0: dat_o <= prer[7:0];
          3'd1: dat_o <= prer[15:8];
          3'd2: dat_o <= {en, ien, 6'b000000};
          3'd3: dat_o <= rxr;
          3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
          default: dat_o <= 8'h00;
        endcase
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            default: ;
          endcase
        end
      end

      if (iack_wr)
        iflag <= 1'b0;

      // command / bus state machine (later assignments take priority)
      if (arb_lost || stop_seen) begin
        st     <= S_IDLE;
        hold   <= 1'b0;
        tip    <= 1'b0;
        al     <= 1'b1;
        iflag  <= 1'b1;
        cnt    <= 16'd0;
        bitcnt <= 4'd0;
      end else if (cmd_go) begin
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        tip    <= 1'b1;
        if (dat_i[7]) al <= 1'b0;
        cnt    <= 16'd0;
        bitcnt <= 4'd0;
        if (dat_i[7])
          st <= hold ? S_RS_L : S_RS_H;
        else if (dat_i[5] | dat_i[4])
          st <= S_BIT_L;
        else
          st <= hold ? S_STO_L0 : S_STO_L1;
      end else if (st == S_IDLE) begin
        cnt    <= 16'd0;
        bitcnt <= 4'd0;
      end else begin
        if (adv)
          cnt <= 16'd0;
        else if (cond)
          cnt <= cnt + 16'd1;

        case (st)
          S_RS_L: if (adv) st <= S_RS_H;
          S_RS_H: if (adv) st <= S_ST_H;
          S_ST_H: if (adv) st <= S_ST_L;
          S_ST_L: begin
            if (adv) begin
              if (c_rd | c_wr) begin
                st     <= S_BIT_L;
                bitcnt <= 4'd0;
              end else if (c_sto) begin
                st <= S_STO_L0;
              end else begin
                st    <= S_IDLE;
                hold  <= 1'b1;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end
          end
          S_BIT_L: if (adv) st <= S_BIT_H;
          S_BIT_H: begin
            if (adv) begin
              if (bitcnt != 4'd8) begin
                if (c_rd) rxr <= {rxr[6:0], sda_i};
                bitcnt <= bitcnt + 4'd1;
                st     <= S_BIT_L;
              end else begin
                if (c_wr) rxack <= sda_i;
                bitcnt <= 4'd0;
                if (c_sto) begin
                  st <= S_STO_L0;
                end else begin
                  st    <= S_IDLE;
                  hold  <= 1'b1;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                end
              end
            end
          end
          S_STO_L1: if (adv) st <= S_STO_L0;
          S_STO_L0: if (adv) st <= S_STO_H0;
          S_STO_H0: if (adv) st <= S_STO_H1;
          S_STO_H1: begin
            if (adv) begin
              st    <= S_IDLE;
              hold  <= 1'b0;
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

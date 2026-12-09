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
    S_IDLE = 4'd0,
    S_HOLD = 4'd1,
    S_R0   = 4'd2,
    S_R1   = 4'd3,
    S_SS   = 4'd4,
    S_BQ0  = 4'd5,
    S_BQ1  = 4'd6,
    S_BQ2  = 4'd7,
    S_BQ3  = 4'd8,
    S_T0   = 4'd9,
    S_T1   = 4'd10,
    S_T2   = 4'd11
  } state_t;

  state_t st;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic        en;
  logic        ien;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        iflag;
  logic        active;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  rdata;
  logic        cmd_sta;
  logic        cmd_sto;
  logic        cmd_rd;
  logic        cmd_wr;
  logic        cmd_ack;
  logic [3:0]  bitcnt;
  logic        prev_scl;
  logic        prev_sda;

  logic acc;
  logic dbit;
  logic arb_en;
  logic can_count;
  logic done;
  logic start_seen;
  logic stop_seen;
  logic stop_arb;
  logic lost_bit;

  // ---------------- combinational helpers ----------------
  always_comb begin
    acc = cyc_i && stb_i && !ack_o;

    if (bitcnt < 4'd8) dbit = cmd_wr ? txr[3'd7 - bitcnt[2:0]] : 1'b1;
    else               dbit = cmd_rd ? cmd_ack : 1'b1;

    can_count  = !scl_o || scl_i;
    done       = can_count && (cnt == 16'd0);

    start_seen = prev_scl && scl_i && prev_sda && !sda_i;
    stop_seen  = prev_scl && scl_i && !prev_sda && sda_i;
    stop_arb   = active && stop_seen && !(st == S_T0 || st == S_T1 || st == S_T2);

    arb_en     = (st == S_BQ2) && dbit && ((bitcnt < 4'd8) ? cmd_wr : cmd_rd);
    lost_bit   = arb_en && done && !sda_i;

    case (adr_i)
      3'd0:    rdata = prer[7:0];
      3'd1:    rdata = prer[15:8];
      3'd2:    rdata = {en, ien, 6'b000000};
      3'd3:    rdata = rxr;
      3'd4:    rdata = {rxack, busy, al, 3'b000, tip, iflag};
      default: rdata = 8'h00;
    endcase
  end

  // ---------------- line drive (Moore outputs of state) ----------------
  always_comb begin
    case (st)
      S_IDLE:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_R0:    begin scl_o = 1'b0; sda_o = 1'b1; end
      S_R1:    begin scl_o = 1'b1; sda_o = 1'b1; end
      S_SS:    begin scl_o = 1'b1; sda_o = 1'b0; end
      S_BQ0:   begin scl_o = 1'b0; sda_o = dbit; end
      S_BQ1:   begin scl_o = 1'b1; sda_o = dbit; end
      S_BQ2:   begin scl_o = 1'b1; sda_o = dbit; end
      S_BQ3:   begin scl_o = 1'b0; sda_o = dbit; end
      S_T0:    begin scl_o = 1'b0; sda_o = 1'b0; end
      S_T1:    begin scl_o = 1'b1; sda_o = 1'b0; end
      S_T2:    begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_comb begin
    inta_o = iflag && ien;
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      active   <= 1'b0;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      bitcnt   <= 4'd0;
      cnt      <= 16'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      if (acc) dat_o <= rdata;

      prev_scl <= scl_i;
      prev_sda <= sda_i;
      if (start_seen)     busy <= 1'b1;
      else if (stop_seen) busy <= 1'b0;

      // bit timer: counts only while the line is allowed to advance
      if (can_count) cnt <= (cnt == 16'd0) ? prer : (cnt - 16'd1);

      // command engine
      if (stop_arb || lost_bit) begin
        st     <= S_IDLE;
        active <= 1'b0;
        tip    <= 1'b0;
        al     <= 1'b1;
        iflag  <= 1'b1;
      end else begin
        case (st)
          S_IDLE, S_HOLD: ;
          S_R0: if (done) st <= S_R1;
          S_R1: if (done) st <= S_SS;
          S_SS: if (done) st <= (cmd_wr || cmd_rd) ? S_BQ0 : S_T0;
          S_BQ0: if (done) st <= S_BQ1;
          S_BQ1: if (done) st <= S_BQ2;
          S_BQ2: if (done) begin
            st <= S_BQ3;
            if (cmd_rd && (bitcnt < 4'd8)) rxr <= {rxr[6:0], sda_i};
            if (cmd_wr && (bitcnt == 4'd8)) rxack <= sda_i;
          end
          S_BQ3: if (done) begin
            if (bitcnt == 4'd8) begin
              bitcnt <= 4'd0;
              if (cmd_sto) begin
                st <= S_T0;
              end else begin
                st     <= S_HOLD;
                active <= 1'b0;
                tip    <= 1'b0;
                iflag  <= 1'b1;
              end
            end else begin
              bitcnt <= bitcnt + 4'd1;
              st     <= S_BQ0;
            end
          end
          S_T0: if (done) st <= S_T1;
          S_T1: if (done) st <= S_T2;
          S_T2: if (done) begin
            st     <= S_IDLE;
            active <= 1'b0;
            tip    <= 1'b0;
            iflag  <= 1'b1;
          end
          default: st <= S_IDLE;
        endcase
      end

      // register writes and command acceptance
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: begin
            if (dat_i[0]) iflag <= 1'b0;
            if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
              cmd_sta <= dat_i[7];
              cmd_sto <= dat_i[6];
              cmd_rd  <= dat_i[5];
              cmd_wr  <= dat_i[4];
              cmd_ack <= dat_i[3];
              active  <= 1'b1;
              tip     <= dat_i[5] | dat_i[4];
              bitcnt  <= 4'd0;
              cnt     <= prer;
              if (dat_i[7]) al <= 1'b0;
              if (dat_i[7]) st <= (st == S_HOLD) ? S_R0 : S_R1;
              else if (dat_i[5] | dat_i[4]) st <= S_BQ0;
              else st <= S_T0;
            end
          end
          default: ;
        endcase
      end
    end
  end

endmodule

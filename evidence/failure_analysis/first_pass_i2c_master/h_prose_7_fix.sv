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
    S_IDLE    = 4'd0,   // no bus held, lines released
    S_HOLD    = 4'd1,   // bus held, scl low, waiting for command
    S_RS_LO   = 4'd2,   // repeated start: sda released, scl low
    S_RS_HI   = 4'd3,   // scl released, sda released
    S_SR      = 4'd4,   // start condition: sda low while scl high
    S_BIT_LO  = 4'd5,   // data slot low half
    S_BIT_HI  = 4'd6,   // data slot high half (sample)
    S_STO_LO  = 4'd7,   // stop: sda low, scl low
    S_STO_HI  = 4'd8,   // stop: scl high, sda low
    S_STO_REL = 4'd9    // stop: sda released while scl high
  } state_t;

  state_t      state;

  // register state
  logic [15:0] prer;
  logic        ctr_en;
  logic        ctr_ien;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        iflag;
  logic        ack_q;

  // command latches
  logic        c_sto;
  logic        c_rd;
  logic        c_wr;
  logic        c_ack;

  // timing and bit counters
  logic [16:0] cnt;
  logic [3:0]  bitcnt;
  logic [16:0] half_end;

  // bus monitor
  logic        scl_prev;
  logic        sda_prev;

  // bus access decode
  logic        acc;
  logic        acc_new;
  logic        wr_cr;
  logic        cmd_go;
  logic [7:0]  rd_val;

  // combinational helpers
  logic        data_bit;
  logic        chk_al;
  logic        in_sto;
  logic        al_now;

  assign acc      = cyc_i & stb_i;
  assign acc_new  = acc & ~ack_q;
  assign ack_o    = ack_q;
  assign inta_o   = iflag & ctr_ien;
  assign half_end = {prer, 1'b1};

  assign wr_cr  = acc_new & we_i & (adr_i == 3'd4);
  assign cmd_go = wr_cr & ctr_en & (dat_i[6] | dat_i[5] | dat_i[4]) &
                  ((state == S_IDLE) || (state == S_HOLD));

  // value driven on sda during data slots (held constant over a whole slot)
  always_comb begin
    if (bitcnt == 4'd8)
      data_bit = c_rd ? c_ack : 1'b1;
    else if (c_wr)
      data_bit = shreg[7];
    else
      data_bit = 1'b1;
  end

  // slots where we send a 1 that must be checked for arbitration
  assign chk_al = ((bitcnt != 4'd8) & c_wr) | ((bitcnt == 4'd8) & c_rd & c_ack);

  assign in_sto = (state == S_STO_LO) || (state == S_STO_HI) || (state == S_STO_REL);

  // arbitration loss: our 1 overridden by slave, or foreign STOP during command
  assign al_now = tip &
                  (((state == S_BIT_HI) & chk_al & data_bit & scl_i & ~sda_i) |
                   (~in_sto & scl_i & scl_prev & ~sda_prev & sda_i));

  // read data multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {ctr_en, ctr_ien, 6'b0};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_val = 8'h00;
    endcase
  end

  // line drive, derived from state
  always_comb begin
    case (state)
      S_IDLE:    begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD:    begin scl_o = 1'b0; sda_o = 1'b1; end
      S_RS_LO:   begin scl_o = 1'b0; sda_o = 1'b1; end
      S_RS_HI:   begin scl_o = 1'b1; sda_o = 1'b1; end
      S_SR:      begin scl_o = 1'b1; sda_o = 1'b0; end
      S_BIT_LO:  begin scl_o = 1'b0; sda_o = data_bit; end
      S_BIT_HI:  begin scl_o = 1'b1; sda_o = data_bit; end
      S_STO_LO:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STO_HI:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STO_REL: begin scl_o = 1'b1; sda_o = 1'b1; end
      default:   begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      shreg    <= 8'h00;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      ack_q    <= 1'b0;
      dat_o    <= 8'h00;
      cnt      <= '0;
      bitcnt   <= 4'd0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
      state    <= S_IDLE;
    end else begin
      ack_q    <= acc_new;
      scl_prev <= scl_i;
      sda_prev <= sda_i;

      // bus START / STOP monitor
      if (scl_i && scl_prev && sda_prev && !sda_i)
        busy <= 1'b1;
      else if (scl_i && scl_prev && !sda_prev && sda_i)
        busy <= 1'b0;

      if (acc_new)
        dat_o <= rd_val;

      // register writes
      if (acc_new && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            ctr_en  <= dat_i[7];
            ctr_ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: begin
            if (dat_i[0]) iflag <= 1'b0;
            if (dat_i[7] && ctr_en) al <= 1'b0;
          end
          default: ;
        endcase
      end

      // command engine
      if (al_now) begin
        state  <= S_IDLE;
        tip    <= 1'b0;
        al     <= 1'b1;
        iflag  <= 1'b1;
        cnt    <= '0;
        bitcnt <= 4'd0;
      end else begin
        case (state)
          S_IDLE, S_HOLD: begin
            if (cmd_go) begin
              tip    <= 1'b1;
              c_sto  <= dat_i[6];
              c_rd   <= dat_i[5];
              c_wr   <= dat_i[4];
              c_ack  <= dat_i[3];
              shreg  <= txr;
              bitcnt <= 4'd0;
              cnt    <= '0;
              if (dat_i[7])
                state <= (state == S_HOLD) ? S_RS_LO : S_RS_HI;
              else if (dat_i[5] | dat_i[4])
                state <= S_BIT_LO;
              else
                state <= S_STO_LO;
            end
          end

          S_RS_LO, S_BIT_LO, S_STO_LO: begin
            if (cnt == half_end) begin
              cnt <= '0;
              case (state)
                S_RS_LO:  state <= S_RS_HI;
                S_BIT_LO: state <= S_BIT_HI;
                default:  state <= S_STO_HI;
              endcase
            end else begin
              cnt <= cnt + 17'd1;
            end
          end

          S_RS_HI, S_SR, S_BIT_HI, S_STO_HI, S_STO_REL: begin
            if (!scl_i) begin
              cnt <= '0;
            end else if (cnt == half_end) begin
              cnt <= '0;
              case (state)
                S_RS_HI: state <= S_SR;
                S_SR:    state <= S_BIT_LO;
                S_BIT_HI: begin
                  if (bitcnt == 4'd8) begin
                    if (c_wr) rxack <= sda_i;
                    if (c_rd) rxr   <= shreg;
                    if (c_sto) begin
                      state <= S_STO_LO;
                    end else begin
                      state <= S_HOLD;
                      tip   <= 1'b0;
                      iflag <= 1'b1;
                    end
                  end else begin
                    shreg  <= c_rd ? {shreg[6:0], sda_i} : {shreg[6:0], 1'b0};
                    bitcnt <= bitcnt + 4'd1;
                    state  <= S_BIT_LO;
                  end
                end
                S_STO_HI: state <= S_STO_REL;
                default: begin
                  state <= S_IDLE;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                end
              endcase
            end else cnt <= cnt + 17'd1;
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule

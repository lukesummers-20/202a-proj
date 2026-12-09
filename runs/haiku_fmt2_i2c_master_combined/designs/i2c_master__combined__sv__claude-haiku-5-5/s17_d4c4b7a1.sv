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
    S_IDLE = 4'd0,   // no command, lines released
    S_HOLD = 4'd1,   // bus held, scl low, waiting for next command
    S_REP0 = 4'd2,   // repeated START: release sda with scl low
    S_RHI  = 4'd3,   // release scl (high phase), sda released
    S_SF   = 4'd4,   // START: sda falls while scl high
    S_SL   = 4'd5,   // scl low after START
    S_BL0  = 4'd6,   // bit low segment 0 (sda set here)
    S_BL1  = 4'd7,   // bit low segment 1
    S_BH   = 4'd8,   // bit high segment (sample / arbitration check)
    S_BL3  = 4'd9,   // bit low segment 3
    S_P0   = 4'd10,  // STOP: sda low with scl low
    S_P1   = 4'd11,  // STOP: scl high, sda low
    S_P2   = 4'd12   // STOP: sda released while scl high
  } state_t;

  state_t      state, nstate;
  logic [15:0] prer, cnt;
  logic        en, ien, rxack, busy, al, tip, iflag;
  logic [7:0]  txr, rxr, sh, rsh, rd_val;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  bitc;
  logic        prev_scl, prev_sda;

  logic acc, wr_acc, cr_go, iack_clr;
  logic hiwait, seg_active, advance, tick;
  logic bit_sda, bus_start, bus_stop, al_act, al_data, al_evt, completion;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign wr_acc   = acc & we_i;
  assign cr_go    = wr_acc & (adr_i == 3'd4) & en & (dat_i[6] | dat_i[5] | dat_i[4]);
  assign iack_clr = wr_acc & (adr_i == 3'd4) & dat_i[0];

  always_comb begin
    hiwait     = (state == S_RHI) || (state == S_SF) || (state == S_BH) ||
                 (state == S_P1)  || (state == S_P2);
    seg_active = (state != S_IDLE) && (state != S_HOLD);
    advance    = !hiwait || scl_i;
    tick       = seg_active && advance && (cnt == prer);
    if (bitc == 4'd8)
      bit_sda = c_rd ? c_ack : 1'b1;
    else
      bit_sda = c_wr ? sh[7] : 1'b1;
    bus_start  = prev_scl & scl_i & prev_sda & ~sda_i;
    bus_stop   = prev_scl & scl_i & ~prev_sda & sda_i;
    al_act     = seg_active && (state != S_P0) && (state != S_P1) && (state != S_P2);
    al_data    = 1'b0;
    if ((state == S_BH) && scl_i && !sda_i) begin
      if (bitc == 4'd8)
        al_data = c_rd & c_ack;
      else
        al_data = c_wr & sh[7];
    end
    al_evt     = (al_act && bus_stop) || al_data;
    completion = ((state == S_P2) && tick) ||
                 ((state == S_BL3) && tick && (bitc == 4'd8) && !c_sto);
  end

  // Bus outputs derived from the state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    unique case (state)
      S_IDLE: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_REP0: begin scl_o = 1'b0; sda_o = 1'b1; end
      S_RHI:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_SF:   begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SL:   begin scl_o = 1'b0; sda_o = 1'b0; end
      S_BL0:  begin scl_o = 1'b0; sda_o = bit_sda; end
      S_BL1:  begin scl_o = 1'b0; sda_o = bit_sda; end
      S_BH:   begin scl_o = 1'b1; sda_o = bit_sda; end
      S_BL3:  begin scl_o = 1'b0; sda_o = bit_sda; end
      S_P0:   begin scl_o = 1'b0; sda_o = 1'b0; end
      S_P1:   begin scl_o = 1'b1; sda_o = 1'b0; end
      S_P2:   begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  // Next state logic
  always_comb begin
    nstate = state;
    unique case (state)
      S_IDLE, S_HOLD: begin
        if (cr_go) begin
          if (dat_i[7])
            nstate = (state == S_HOLD) ? S_REP0 : S_RHI;
          else if (dat_i[5] | dat_i[4])
            nstate = S_BL0;
          else
            nstate = S_P0;
        end
      end
      S_REP0: if (tick) nstate = S_RHI;
      S_RHI:  if (tick) nstate = S_SF;
      S_SF:   if (tick) nstate = S_SL;
      S_SL:   if (tick) nstate = S_BL0;
      S_BL0:  if (tick) nstate = S_BL1;
      S_BL1:  if (tick) nstate = S_BH;
      S_BH:   if (tick) nstate = S_BL3;
      S_BL3: begin
        if (tick) begin
          if (bitc == 4'd8)
            nstate = c_sto ? S_P0 : S_HOLD;
          else
            nstate = S_BL0;
        end
      end
      S_P0:   if (tick) nstate = S_P1;
      S_P1:   if (tick) nstate = S_P2;
      S_P2:   if (tick) nstate = S_IDLE;
      default: nstate = S_IDLE;
    endcase
    if (al_evt) nstate = S_IDLE;
  end

  // Register read mux
  always_comb begin
    unique case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {en, ien, 6'b0};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_val = 8'h00;
    endcase
  end

  assign inta_o = ien & iflag;

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      en      <= 1'b0;
      ien     <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      sh      <= 8'h00;
      rsh     <= 8'h00;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      iflag   <= 1'b0;
      c_sta   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      bitc    <= 4'd0;
      cnt     <= 16'd0;
      state   <= S_IDLE;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      state    <= nstate;

      // bit timing counter
      if ((nstate != state) || !seg_active)
        cnt <= 16'd0;
      else if (advance)
        cnt <= cnt + 16'd1;

      // host register writes
      if (wr_acc) begin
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

      if (acc) dat_o <= rd_val;

      // command latch and bit counter
      if (cr_go) begin
        bitc  <= 4'd0;
        sh    <= txr;
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
      end else if ((state == S_BL3) && tick && (bitc != 4'd8)) begin
        bitc <= bitc + 4'd1;
        sh   <= {sh[6:0], 1'b0};
      end

      // sampling of sda_i during high phase
      if ((state == S_BH) && tick) begin
        if (bitc != 4'd8)
          rsh <= {rsh[6:0], sda_i};
        if ((bitc == 4'd7) && c_rd)
          rxr <= {rsh[6:0], sda_i};
        if ((bitc == 4'd8) && c_wr)
          rxack <= sda_i;
      end

      // tip / interrupt flag / arbitration lost
      if (cr_go) tip <= dat_i[5] | dat_i[4];
      if (completion || al_evt) tip <= 1'b0;

      if (iack_clr) iflag <= 1'b0;
      if (completion || al_evt) iflag <= 1'b1;

      if (cr_go && dat_i[7]) al <= 1'b0;
      if (al_evt) al <= 1'b1;

      // bus status
      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;
    end
  end

endmodule

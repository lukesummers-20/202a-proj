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
    S_RS_LO,
    S_START1,
    S_START2,
    S_START3,
    S_BLO1,
    S_BLO2,
    S_BHI1,
    S_BHI2,
    S_BLO3,
    S_STO0,
    S_STO1,
    S_STO2,
    S_HOLD
  } state_t;

  state_t st, st_n;

  // registers
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, sh;
  logic        c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, iflag, held;
  logic [15:0] cnt;
  logic [3:0]  bitcnt;
  logic        prev_scl, prev_sda;

  // combinational helpers
  logic        access, cr_wr, cmd_acc;
  logic        acc_sta, acc_sto, acc_rd, acc_wr;
  logic        scl_c, sda_c;
  logic        bit_sda, check_en;
  logic        counting, cnt_hold, phase_done, ticking;
  logic        al_hit, al_event, stop_det, start_det, in_cmd;
  logic        done_ev;
  state_t      dispatch_st, after_st, bytedone_st;

  assign access   = cyc_i & stb_i & ~ack_o;
  assign cr_wr    = access & we_i & (adr_i == 3'd4);
  assign acc_sta  = dat_i[7];
  assign acc_sto  = dat_i[6];
  assign acc_rd   = dat_i[5];
  assign acc_wr   = dat_i[4];
  assign cmd_acc  = cr_wr & en & (acc_sto | acc_rd | acc_wr) &
                    ((st == S_IDLE) || (st == S_HOLD));

  assign dispatch_st  = acc_sta ? (held ? S_RS_LO : S_START1) :
                        ((acc_rd | acc_wr) ? S_BLO1 : S_STO0);
  assign after_st     = (c_rd | c_wr) ? S_BLO1 : (c_sto ? S_STO0 : S_HOLD);
  assign bytedone_st  = c_sto ? S_STO0 : S_HOLD;

  // data bit value driven during bit states
  assign bit_sda = c_wr ? ((bitcnt != 4'd8) ? sh[7] : 1'b1)
                        : ((bitcnt != 4'd8) ? 1'b1 : c_ack);

  // bus line outputs from state
  always_comb begin
    scl_c = 1'b1;
    sda_c = 1'b1;
    case (st)
      S_IDLE:   begin scl_c = 1'b1; sda_c = 1'b1; end
      S_RS_LO:  begin scl_c = 1'b0; sda_c = 1'b1; end
      S_START1: begin scl_c = 1'b1; sda_c = 1'b1; end
      S_START2: begin scl_c = 1'b1; sda_c = 1'b0; end
      S_START3: begin scl_c = 1'b0; sda_c = 1'b0; end
      S_BLO1,
      S_BLO2,
      S_BLO3:   begin scl_c = 1'b0; sda_c = bit_sda; end
      S_BHI1,
      S_BHI2:   begin scl_c = 1'b1; sda_c = bit_sda; end
      S_STO0:   begin scl_c = 1'b0; sda_c = 1'b0; end
      S_STO1:   begin scl_c = 1'b1; sda_c = 1'b0; end
      S_STO2:   begin scl_c = 1'b1; sda_c = 1'b1; end
      S_HOLD:   begin scl_c = 1'b0; sda_c = 1'b1; end
      default:  begin scl_c = 1'b1; sda_c = 1'b1; end
    endcase
  end

  assign scl_o = scl_c;
  assign sda_o = sda_c;

  // phase timing
  assign counting   = !((st == S_IDLE) || (st == S_HOLD));
  assign cnt_hold   = !scl_c || scl_i;   // wait for clock stretching
  assign phase_done = counting && cnt_hold && (cnt == 16'd0);
  assign ticking    = counting && cnt_hold && (cnt != 16'd0);

  // bus monitoring
  assign stop_det  = scl_i && !prev_sda && sda_i;
  assign start_det = scl_i && prev_sda && !sda_i;

  // arbitration
  assign check_en = (c_wr && (bitcnt != 4'd8)) || (c_rd && (bitcnt == 4'd8));
  assign al_hit   = ((st == S_BHI1) || (st == S_BHI2)) && check_en &&
                    sda_c && !sda_i && scl_i;
  assign in_cmd   = !((st == S_IDLE) || (st == S_HOLD) ||
                      (st == S_STO0) || (st == S_STO1) || (st == S_STO2));
  assign al_event = al_hit || (stop_det && in_cmd);

  // next state
  always_comb begin
    st_n = st;
    if (al_event) begin
      st_n = S_IDLE;
    end else begin
      case (st)
        S_IDLE,
        S_HOLD:   if (cmd_acc) st_n = dispatch_st;
        S_RS_LO:  if (phase_done) st_n = S_START1;
        S_START1: if (phase_done) st_n = S_START2;
        S_START2: if (phase_done) st_n = S_START3;
        S_START3: if (phase_done) st_n = after_st;
        S_BLO1:   if (phase_done) st_n = S_BLO2;
        S_BLO2:   if (phase_done) st_n = S_BHI1;
        S_BHI1:   if (phase_done) st_n = S_BHI2;
        S_BHI2:   if (phase_done) st_n = (bitcnt == 4'd8) ? S_BLO3 : S_BLO1;
        S_BLO3:   if (phase_done) st_n = bytedone_st;
        S_STO0:   if (phase_done) st_n = S_STO1;
        S_STO1:   if (phase_done) st_n = S_STO2;
        S_STO2:   if (phase_done) st_n = S_IDLE;
        default:  st_n = S_IDLE;
      endcase
    end
  end

  // command completion event
  assign done_ev = !al_event &&
                   (((st_n == S_HOLD) && (st != S_HOLD)) ||
                    ((st == S_STO2) && phase_done));

  // register read mux
  logic [7:0] rd_mux;
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b0, tip, iflag};
      default: rd_mux = 8'h00;
    endcase
  end

  assign inta_o = iflag & ien;

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      held     <= 1'b0;
      cnt      <= 16'd0;
      bitcnt   <= 4'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      st       <= S_IDLE;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= access;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      // register bus access
      if (access) begin
        dat_o <= rd_mux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: begin
              if (dat_i[0]) iflag <= 1'b0;   // IACK clear
            end
            default: ;
          endcase
        end
      end

      // AL cleared by a command with STA
      if (cr_wr && acc_sta) al <= 1'b0;

      // command acceptance
      if (cmd_acc) begin
        c_sto  <= acc_sto;
        c_rd   <= acc_rd;
        c_wr   <= acc_wr;
        c_ack  <= dat_i[3];
        sh     <= txr;
        bitcnt <= 4'd0;
      end
      if (cmd_acc && (acc_rd | acc_wr)) tip <= 1'b1;

      // bit engine: sample / shift on end of high phase 2
      if ((st == S_BHI2) && phase_done) begin
        if (bitcnt != 4'd8) begin
          bitcnt <= bitcnt + 4'd1;
          if (c_rd) sh <= {sh[6:0], sda_i};
          else      sh <= {sh[6:0], 1'b0};
        end else if (c_wr) begin
          rxack <= sda_i;
        end
      end

      // received byte latched at end of byte
      if ((st == S_BLO3) && phase_done && c_rd) rxr <= sh;

      // bus status
      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // held bus indication
      if ((st == S_START2) && phase_done) held <= 1'b1;
      else if (((st == S_STO2) && phase_done) || al_event) held <= 1'b0;

      // arbitration lost
      if (al_event) al <= 1'b1;

      // TIP
      if (done_ev || al_event) tip <= 1'b0;

      // interrupt flag
      if (done_ev || al_event) iflag <= 1'b1;

      // phase counter
      if (st_n != st) cnt <= prer;
      else if (ticking) cnt <= cnt - 16'd1;

      st <= st_n;
    end
  end

endmodule

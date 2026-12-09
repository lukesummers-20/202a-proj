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

  typedef enum logic [1:0] {
    S_IDLE = 2'd0,
    S_STA  = 2'd1,
    S_BIT  = 2'd2,
    S_STO  = 2'd3
  } state_t;

  state_t      state;
  logic [1:0]  ph;
  logic [15:0] tmr;
  logic [3:0]  bitcnt;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, sh;
  logic        cr_sta, cr_sto, cr_rd, cr_wr, cr_ack;
  logic        hold, tip, al, if_flag, busy, rxack;
  logic        prev_scl, prev_sda;

  logic        acc, cmd, full, adv, start_evt, stop_evt;
  logic        bit_chk, arb_lost, abort;
  logic [7:0]  rd_data;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign cmd       = acc & we_i & (adr_i == 3'd4) & en &
                     (dat_i[6] | dat_i[5] | dat_i[4]);
  assign full      = (tmr == prer);
  assign adv       = full & ((ph != 2'd1) | scl_i);
  assign start_evt = scl_i & prev_scl & ~sda_i & prev_sda;
  assign stop_evt  = scl_i & prev_scl & sda_i & ~prev_sda;
  assign bit_chk   = (cr_wr & (bitcnt != 4'd8)) | (cr_rd & (bitcnt == 4'd8));
  assign arb_lost  = (state == S_BIT) & (ph == 2'd2) & full & bit_chk & sda_o & ~sda_i;
  assign abort     = ((state != S_IDLE) && (state != S_STO) && stop_evt) | arb_lost;

  always_comb begin
    case (adr_i)
      3'd0:    rd_data = prer[7:0];
      3'd1:    rd_data = prer[15:8];
      3'd2:    rd_data = {en, ien, 6'b000000};
      3'd3:    rd_data = rxr;
      3'd4:    rd_data = {rxack, busy, al, 3'b000, tip, if_flag};
      default: rd_data = 8'h00;
    endcase
  end

  always_comb begin
    inta_o = if_flag & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      ph       <= 2'd0;
      tmr      <= 16'd0;
      bitcnt   <= 4'd0;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      cr_sta   <= 1'b0;
      cr_sto   <= 1'b0;
      cr_rd    <= 1'b0;
      cr_wr    <= 1'b0;
      cr_ack   <= 1'b0;
      hold     <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      if_flag      <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      if (start_evt)     busy <= 1'b1;
      else if (stop_evt) busy <= 1'b0;

      if (acc) dat_o <= rd_data;

      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: if (dat_i[0]) if_flag <= 1'b0;
          default: ;
        endcase
      end

      // phase timer
      if (state == S_IDLE || cmd || adv) tmr <= 16'd0;
      else if (ph == 2'd1 && !scl_i)     tmr <= 16'd0;
      else if (!full)                    tmr <= tmr + 16'd1;

      if (cmd) begin
        cr_sta <= dat_i[7];
        cr_sto <= dat_i[6];
        cr_rd  <= dat_i[5];
        cr_wr  <= dat_i[4];
        cr_ack <= dat_i[3];
        tip    <= dat_i[5] | dat_i[4];
        sh     <= txr;
        bitcnt <= 4'd0;
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[7]) begin
          state <= S_STA;
          ph    <= hold ? 2'd0 : 2'd1;
        end else if (dat_i[5] | dat_i[4]) begin
          state <= S_BIT;
          ph    <= 2'd0;
        end else begin
          state <= S_STO;
          ph    <= 2'd0;
        end
      end else if (abort) begin
        state <= S_IDLE;
        al    <= 1'b1;
        if_flag   <= 1'b1;
        tip   <= 1'b0;
        hold  <= 1'b0;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
      end else begin
        case (state)
          S_IDLE: begin
            if (!hold) begin
              scl_o <= 1'b1;
              sda_o <= 1'b1;
            end
          end

          S_STA: begin
            case (ph)
              2'd0:    begin scl_o <= 1'b0; sda_o <= 1'b1; end
              2'd1:    begin scl_o <= 1'b1; sda_o <= 1'b1; end
              2'd2:    begin scl_o <= 1'b1; sda_o <= 1'b0; end
              default: begin scl_o <= 1'b0; sda_o <= 1'b0; end
            endcase
            if (adv) begin
              ph <= ph + 2'd1;
              if (ph == 2'd3) begin
                state  <= S_BIT;
                hold   <= 1'b1;
                bitcnt <= 4'd0;
              end
            end
          end

          S_BIT: begin
            case (ph)
              2'd0: begin
                scl_o <= 1'b0;
                if (bitcnt != 4'd8) sda_o <= cr_rd | sh[7];
                else                sda_o <= cr_rd ? cr_ack : 1'b1;
              end
              2'd1:    scl_o <= 1'b1;
              2'd2:    scl_o <= 1'b1;
              default: scl_o <= 1'b0;
            endcase
            if (adv) begin
              ph <= ph + 2'd1;
              if (ph == 2'd2) begin
                if (cr_wr && (bitcnt != 4'd8))      sh <= {sh[6:0], 1'b0};
                else if (cr_rd && (bitcnt != 4'd8)) sh <= {sh[6:0], sda_i};
                if (cr_wr && (bitcnt == 4'd8))      rxack <= sda_i;
              end
              if (ph == 2'd3) begin
                if (bitcnt == 4'd8) begin
                  if (cr_rd) rxr <= sh;
                  if (cr_sto) begin
                    state <= S_STO;
                    ph    <= 2'd0;
                  end else begin
                    state <= S_IDLE;
                    if_flag   <= 1'b1;
                    tip   <= 1'b0;
                    if (cr_rd) rxr <= sh;
                  end
                end else begin
                  bitcnt <= bitcnt + 4'd1;
                  ph     <= 2'd0;
                end
              end
            end
          end

          S_STO: begin
            case (ph)
              2'd0:    begin scl_o <= 1'b0; sda_o <= 1'b0; end
              2'd1:    begin scl_o <= 1'b1; sda_o <= 1'b0; end
              default: begin scl_o <= 1'b1; sda_o <= 1'b1; end
            endcase
            if (adv) begin
              ph <= ph + 2'd1;
              if (ph == 2'd2) begin
                state <= S_IDLE;
                if_flag   <= 1'b1;
                tip   <= 1'b0;
                hold  <= 1'b0;
              end
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule

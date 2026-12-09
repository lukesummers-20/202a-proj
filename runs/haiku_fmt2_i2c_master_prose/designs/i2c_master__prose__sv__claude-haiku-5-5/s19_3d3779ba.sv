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
    S_IDLE, S_SF_B, S_SF_C, S_RS_A, S_RS_B, S_RS_C, S_ST_D,
    S_BL0, S_BH1, S_BH2, S_BL3, S_SO_A, S_SO_B, S_SO_C, S_SO_D
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        tip, al, iflag, rxack, busy;
  logic [15:0] pcnt;
  logic [3:0]  bitcnt;
  logic        c_rd, c_wr, c_sto, c_ack;
  logic        busheld;
  logic        idle_scl, idle_sda;
  logic        scl_d, sda_d;

  logic scl_now, sda_now, byte_sda, gate, qdone, chk, al_hit, stop_hit, is_so, al_evt;

  // Data/ack bit driven during byte phase
  always_comb begin
    if (c_wr && (bitcnt < 4'd8))
      byte_sda = txr[3'd7 - bitcnt[2:0]];
    else if (c_rd && (bitcnt == 4'd8))
      byte_sda = c_ack;
    else
      byte_sda = 1'b1;
  end

  // Per-state line levels
  always_comb begin
    scl_now = 1'b1;
    sda_now = 1'b1;
    case (state)
      S_IDLE:        begin scl_now = idle_scl; sda_now = idle_sda; end
      S_SF_B:        begin scl_now = 1'b1; sda_now = 1'b1; end
      S_SF_C:        begin scl_now = 1'b1; sda_now = 1'b0; end
      S_RS_A:        begin scl_now = 1'b0; sda_now = 1'b1; end
      S_RS_B:        begin scl_now = 1'b1; sda_now = 1'b1; end
      S_RS_C:        begin scl_now = 1'b1; sda_now = 1'b0; end
      S_ST_D:        begin scl_now = 1'b0; sda_now = 1'b0; end
      S_BL0, S_BL3:  begin scl_now = 1'b0; sda_now = byte_sda; end
      S_BH1, S_BH2:  begin scl_now = 1'b1; sda_now = byte_sda; end
      S_SO_A:        begin scl_now = 1'b0; sda_now = 1'b1; end
      S_SO_B:        begin scl_now = 1'b0; sda_now = 1'b0; end
      S_SO_C:        begin scl_now = 1'b1; sda_now = 1'b0; end
      S_SO_D:        begin scl_now = 1'b1; sda_now = 1'b1; end
      default:       begin scl_now = 1'b1; sda_now = 1'b1; end
    endcase
  end

  always_comb begin
    scl_o = scl_now;
    sda_o = sda_now;
  end

  always_comb begin
    inta_o = iflag & ien;
  end

  // Timing / event decode
  always_comb begin
    gate     = !scl_now || scl_i;
    qdone    = (state != S_IDLE) && gate && (pcnt == prer);
    is_so    = (state == S_SO_A) || (state == S_SO_B) || (state == S_SO_C) || (state == S_SO_D);
    chk      = (c_wr && (bitcnt < 4'd8)) || (c_rd && (bitcnt == 4'd8));
    al_hit   = ((state == S_BH1) || (state == S_BH2)) && scl_i && chk && byte_sda && !sda_i;
    stop_hit = scl_i && scl_d && !sda_d && sda_i;
    al_evt   = (state != S_IDLE) && !is_so && (al_hit || stop_hit);
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      tip      <= 1'b0;
      al       <= 1'b0;
      iflag    <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      state    <= S_IDLE;
      pcnt     <= 16'd0;
      bitcnt   <= 4'd0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_sto    <= 1'b0;
      c_ack    <= 1'b0;
      busheld  <= 1'b0;
      idle_scl <= 1'b1;
      idle_sda <= 1'b1;
      scl_d    <= 1'b1;
      sda_d    <= 1'b1;
    end else begin
      scl_d <= scl_i;
      sda_d <= sda_i;

      // Bus-level START / STOP tracking for BUSY
      if (scl_i && scl_d && sda_d && !sda_i)
        busy <= 1'b1;
      else if (stop_hit)
        busy <= 1'b0;

      // Register bus interface
      ack_o <= cyc_i && stb_i && !ack_o;
      if (cyc_i && stb_i && !ack_o) begin
        case (adr_i)
          3'd0: begin
            if (we_i) prer[7:0] <= dat_i;
            dat_o <= prer[7:0];
          end
          3'd1: begin
            if (we_i) prer[15:8] <= dat_i;
            dat_o <= prer[15:8];
          end
          3'd2: begin
            if (we_i) begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            dat_o <= {en, ien, 6'b0};
          end
          3'd3: begin
            if (we_i) txr <= dat_i;
            dat_o <= rxr;
          end
          3'd4: begin
            if (we_i) begin
              if (dat_i[0]) iflag <= 1'b0;
              if (en && (state == S_IDLE) && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                bitcnt <= 4'd0;
                if (dat_i[5] || dat_i[4]) tip <= 1'b1;
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[7])
                  state <= busheld ? S_RS_A : S_SF_B;
                else if (dat_i[5] || dat_i[4])
                  state <= S_BL0;
                else
                  state <= S_SO_A;
              end
            end
            dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
          end
          default: dat_o <= 8'h00;
        endcase
      end

      // Shadow of the bus levels while active (used to hold lines in idle)
      if (state != S_IDLE) begin
        idle_scl <= scl_now;
        idle_sda <= sda_now;
      end

      // Bit-timing counter (stretch-aware)
      if ((state == S_IDLE) || qdone || al_evt)
        pcnt <= 16'd0;
      else if (gate)
        pcnt <= pcnt + 16'd1;

      // Command sequencer
      case (state)
        S_IDLE: ;
        S_SF_B: if (qdone) state <= S_SF_C;
        S_SF_C: if (qdone) state <= S_ST_D;
        S_RS_A: if (qdone) state <= S_RS_B;
        S_RS_B: if (qdone) state <= S_RS_C;
        S_RS_C: if (qdone) state <= S_ST_D;
        S_ST_D: if (qdone) begin
          state  <= S_BL0;
          bitcnt <= 4'd0;
        end
        S_BL0: if (qdone) state <= S_BH1;
        S_BH1: if (qdone) state <= S_BH2;
        S_BH2: if (qdone) begin
          if (c_wr && (bitcnt == 4'd8)) rxack <= sda_i;
          if (c_rd && (bitcnt < 4'd8))  rxr   <= {rxr[6:0], sda_i};
          state <= S_BL3;
        end
        S_BL3: if (qdone) begin
          if (bitcnt == 4'd8) begin
            if (c_sto) begin
              state <= S_SO_A;
            end else begin
              state   <= S_IDLE;
              iflag   <= 1'b1;
              tip     <= 1'b0;
              busheld <= 1'b1;
            end
          end else begin
            bitcnt <= bitcnt + 4'd1;
            state  <= S_BL0;
          end
        end
        S_SO_A: if (qdone) state <= S_SO_B;
        S_SO_B: if (qdone) state <= S_SO_C;
        S_SO_C: if (qdone) state <= S_SO_D;
        S_SO_D: if (qdone) begin
          state   <= S_IDLE;
          iflag   <= 1'b1;
          tip     <= 1'b0;
          busheld <= 1'b0;
        end
        default: state <= S_IDLE;
      endcase

      // Arbitration lost: release both lines, abandon command
      if (al_evt) begin
        state    <= S_IDLE;
        al       <= 1'b1;
        iflag    <= 1'b1;
        tip      <= 1'b0;
        busheld  <= 1'b0;
        idle_scl <= 1'b1;
        idle_sda <= 1'b1;
      end
    end
  end

endmodule

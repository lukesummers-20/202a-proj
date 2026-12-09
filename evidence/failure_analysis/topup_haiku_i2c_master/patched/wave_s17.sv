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
    ST_IDLE,
    ST_S0, ST_S1, ST_S2, ST_S3,        // START sequence
    ST_B0, ST_B1, ST_B2, ST_B3,        // byte bit slot quarter phases
    ST_T0, ST_T1, ST_T2                // STOP sequence
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr, sh;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        if_r, tip, al, busy, rxack;
  logic        hold_scl, hold_sda, sda_prev;
  logic [3:0]  bitn;
  logic [15:0] pcnt;

  logic        bit_sda;
  logic        count_en, phase_end, stop_edge, core_active, drive_one;
  logic [7:0]  rd_mux;

  // ---------------------------------------------------------------
  // Combinational outputs and helpers
  // ---------------------------------------------------------------
  assign bit_sda    = (bitn == 4'd8) ? (~cmd_rd | cmd_ack) : (~cmd_wr | sh[7]);
  assign count_en   = (scl_o == 1'b0) | scl_i;
  assign phase_end  = (st != ST_IDLE) && count_en && (pcnt == prer);
  assign stop_edge  = scl_i & ~sda_prev & sda_i;
  assign core_active = (st != ST_IDLE) && (st != ST_T0) && (st != ST_T1) && (st != ST_T2);
  assign drive_one  = (bitn != 4'd8) ? (cmd_wr & sh[7]) : (cmd_rd & cmd_ack);

  always_comb begin
    scl_o = hold_scl;
    sda_o = hold_sda;
    case (st)
      ST_S0: begin scl_o = 1'b0; sda_o = 1'b1; end
      ST_S1: begin scl_o = 1'b1; sda_o = 1'b1; end
      ST_S2: begin scl_o = 1'b1; sda_o = 1'b0; end
      ST_S3: begin scl_o = 1'b0; sda_o = 1'b0; end
      ST_B0: begin scl_o = 1'b0; sda_o = bit_sda; end
      ST_B1: begin scl_o = 1'b1; sda_o = bit_sda; end
      ST_B2: begin scl_o = 1'b1; sda_o = bit_sda; end
      ST_B3: begin scl_o = 1'b0; sda_o = bit_sda; end
      ST_T0: begin scl_o = 1'b0; sda_o = 1'b0; end
      ST_T1: begin scl_o = 1'b1; sda_o = 1'b0; end
      ST_T2: begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = hold_scl; sda_o = hold_sda; end
    endcase
  end

  always_comb begin
    inta_o = if_r & ctr_ien;
  end

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {ctr_en, ctr_ien, 6'b0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, if_r};
      default: rd_mux = 8'h00;
    endcase
  end

  // ---------------------------------------------------------------
  // Sequential logic
  // ---------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= ST_IDLE;
      prer     <= 16'hFFFF;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      if_r     <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      hold_scl <= 1'b1;
      hold_sda <= 1'b1;
      sda_prev <= 1'b1;
      bitn     <= 4'd0;
      pcnt     <= 16'd0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      sda_prev <= sda_i;
      ack_o    <= 1'b0;

      // remember the last driven line levels for the idle state
      if (st != ST_IDLE) begin
        hold_scl <= scl_o;
        hold_sda <= sda_o;
      end

      // bus busy tracking (START / STOP on the bus)
      if (scl_i && sda_prev && !sda_i)
        busy <= 1'b1;
      else if (scl_i && !sda_prev && sda_i)
        busy <= 1'b0;

      // phase timer
      if ((st == ST_IDLE) || !count_en || (pcnt == prer))
        pcnt <= 16'd0;
      else
        pcnt <= pcnt + 16'd1;

      // ----- bus access -----
      if (cyc_i && stb_i && !ack_o) begin
        ack_o <= 1'b1;
        dat_o <= rd_mux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              ctr_en  <= dat_i[7];
              ctr_ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: begin
              if (dat_i[0]) if_r <= 1'b0;
              if (ctr_en && (st == ST_IDLE) && (dat_i[4] | dat_i[5] | dat_i[6])) begin
                cmd_sta <= dat_i[7];
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                sh      <= txr;
                bitn    <= 4'd0;
                tip     <= 1'b1;
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[7])
                  st <= ST_S0;
                else if (dat_i[5] | dat_i[4])
                  st <= ST_B0;
                else
                  st <= ST_T0;
              end
            end
            default: ;
          endcase
        end
      end

      // ----- command sequencer -----
      if (st != ST_IDLE) begin
        if (core_active && stop_edge) begin
          // lost arbitration: another device generated a STOP
          st       <= ST_IDLE;
          hold_scl <= 1'b1;
          hold_sda <= 1'b1;
          al       <= 1'b1;
          if_r     <= 1'b1;
          tip      <= 1'b0;
        end else if (phase_end) begin
          case (st)
            ST_S0: st <= ST_S1;
            ST_S1: st <= ST_S2;
            ST_S2: st <= ST_S3;
            ST_S3: st <= ST_B0;
            ST_B0: st <= ST_B1;
            ST_B1: st <= ST_B2;
            ST_B2: begin
              if (drive_one && !sda_i) begin
                // lost arbitration: our released 1 was pulled low
                st       <= ST_IDLE;
                hold_scl <= 1'b1;
                hold_sda <= 1'b1;
                al       <= 1'b1;
                if_r     <= 1'b1;
                tip      <= 1'b0;
              end else begin
                st <= ST_B3;
                if (bitn != 4'd8 && cmd_rd)
                  sh <= {sh[6:0], sda_i};
                if (bitn == 4'd8) begin
                  rxack <= sda_i;
                  if (cmd_rd) rxr <= sh;
                end
              end
            end
            ST_B3: begin
              if (bitn != 4'd8) begin
                if (cmd_wr) sh <= {sh[6:0], 1'b0};
                bitn <= bitn + 4'd1;
                st   <= ST_B0;
              end else begin
                if (cmd_sto) begin
                  st <= ST_T0;
                end else begin
                  st   <= ST_IDLE;
                  if_r <= 1'b1;
                  tip  <= 1'b0;
                end
              end
            end
            ST_T0: st <= ST_T1;
            ST_T1: st <= ST_T2;
            ST_T2: begin
              st   <= ST_IDLE;
              if_r <= 1'b1;
              tip  <= 1'b0;
            end
            default: st <= ST_IDLE;
          endcase
        end
      end
    end
  end

endmodule

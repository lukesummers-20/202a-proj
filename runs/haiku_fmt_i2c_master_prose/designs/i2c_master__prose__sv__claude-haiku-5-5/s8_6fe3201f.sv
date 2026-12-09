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
    S_IDLE  = 3'd0,
    S_START = 3'd1,
    S_BIT   = 3'd2,
    S_ACK   = 3'd3,
    S_STOP  = 3'd4
  } st_t;

  st_t        st;
  logic [1:0] phase;
  logic [15:0] cnt;
  logic [3:0] bitcnt;
  logic       held;

  logic [15:0] prer;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr;
  logic        rxack, busy, al, iflag;

  logic cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;

  logic sda_q, scl_q;
  logic scl_d, sda_d;
  logic bitval;
  logic new_acc, cmd_go;
  logic tick, last, arb_chk, lost;
  logic tip;
  logic [7:0] rd_data;

  assign new_acc = cyc_i & stb_i & ~ack_o;
  assign tip     = (st != S_IDLE);

  // Register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rd_data = prer[7:0];
      3'd1:    rd_data = prer[15:8];
      3'd2:    rd_data = {ctr_en, ctr_ien, 6'b000000};
      3'd3:    rd_data = rxr;
      3'd4:    rd_data = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_data = 8'h00;
    endcase
  end

  // Command write decode (only accepted when idle and enabled)
  always_comb begin
    cmd_go = new_acc & we_i & (adr_i == 3'd4) & ctr_en & (st == S_IDLE) &
             (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]);
  end

  // Bit value driven during data / ack phases
  always_comb begin
    if (st == S_BIT)
      bitval = cmd_wr ? txr[~bitcnt[2:0]] : 1'b1;
    else if (st == S_ACK)
      bitval = cmd_wr ? 1'b1 : cmd_ack;
    else
      bitval = 1'b1;
  end

  // Next-state line drive (registered onto the outputs)
  always_comb begin
    scl_d = 1'b1;
    sda_d = 1'b1;
    case (st)
      S_IDLE: begin
        scl_d = ~held;
        sda_d = held ? sda_o : 1'b1;
      end
      S_START: begin
        case (phase)
          2'd0:    begin scl_d = ~held; sda_d = 1'b1; end
          2'd1:    begin scl_d = 1'b1;  sda_d = 1'b1; end
          2'd2:    begin scl_d = 1'b1;  sda_d = 1'b0; end
          default: begin scl_d = 1'b0;  sda_d = 1'b0; end
        endcase
      end
      S_BIT, S_ACK: begin
        scl_d = (phase == 2'd1) || (phase == 2'd2);
        sda_d = bitval;
      end
      S_STOP: begin
        case (phase)
          2'd0:    begin scl_d = 1'b0; sda_d = 1'b0; end
          2'd1:    begin scl_d = 1'b1; sda_d = 1'b0; end
          2'd2:    begin scl_d = 1'b1; sda_d = 1'b0; end
          default: begin scl_d = 1'b1; sda_d = 1'b1; end
        endcase
      end
      default: begin
        scl_d = 1'b1;
        sda_d = 1'b1;
      end
    endcase
  end

  // Phase timing helpers
  always_comb begin
    tick    = (phase == 2'd1) ? scl_i : 1'b1;
    last    = (cnt == prer);
    arb_chk = ((st == S_BIT) && cmd_wr && txr[~bitcnt[2:0]]) ||
              ((st == S_ACK) && cmd_rd && cmd_ack);
    lost    = (st != S_IDLE) && (st != S_STOP) &&
              ((scl_q && scl_i && !sda_q && sda_i) ||
               (arb_chk && (phase == 2'd2) && !sda_i));
  end

  always_comb begin
    inta_o = iflag & ctr_ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st      <= S_IDLE;
      phase   <= 2'd0;
      cnt     <= 16'd0;
      bitcnt  <= 4'd0;
      held    <= 1'b0;
      prer    <= 16'hFFFF;
      ctr_en  <= 1'b0;
      ctr_ien <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      iflag   <= 1'b0;
      cmd_sta <= 1'b0;
      cmd_sto <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_wr  <= 1'b0;
      cmd_ack <= 1'b0;
      sda_q   <= 1'b1;
      scl_q   <= 1'b1;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      ack_o <= 1'b0;
      scl_o <= scl_d;
      sda_o <= sda_d;
      sda_q <= sda_i;
      scl_q <= scl_i;

      // Bus-level BUSY tracking
      if (scl_q && scl_i && sda_q && !sda_i)
        busy <= 1'b1;
      else if (scl_q && scl_i && !sda_q && sda_i)
        busy <= 1'b0;

      // Register access
      if (new_acc) begin
        ack_o <= 1'b1;
        dat_o <= rd_data;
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
              if (dat_i[0]) iflag <= 1'b0;
            end
            default: ;
          endcase
        end
      end

      // Command engine
      if (st != S_IDLE) begin
        if (lost) begin
          st   <= S_IDLE;
          held <= 1'b0;
          al   <= 1'b1;
          iflag <= 1'b1;
        end else if (tick) begin
          if (!last) begin
            cnt <= cnt + 16'd1;
          end else begin
            cnt   <= 16'd0;
            phase <= phase + 2'd1;
            // sample at end of high phase
            if (phase == 2'd2) begin
              if (st == S_BIT && cmd_rd)
                rxr <= {rxr[6:0], sda_i};
              if (st == S_ACK && cmd_wr)
                rxack <= sda_i;
            end
            if (phase == 2'd3) begin
              case (st)
                S_START: begin
                  if (cmd_rd || cmd_wr) begin
                    st     <= S_BIT;
                    bitcnt <= 4'd0;
                  end else if (cmd_sto) begin
                    st <= S_STOP;
                  end else begin
                    st    <= S_IDLE;
                    held  <= 1'b1;
                    iflag <= 1'b1;
                  end
                end
                S_BIT: begin
                  if (bitcnt == 4'd7) begin
                    st     <= S_ACK;
                    bitcnt <= 4'd0;
                  end else begin
                    bitcnt <= bitcnt + 4'd1;
                  end
                end
                S_ACK: begin
                  if (cmd_sto) begin
                    st <= S_STOP;
                  end else begin
                    st    <= S_IDLE;
                    held  <= 1'b1;
                    iflag <= 1'b1;
                  end
                end
                S_STOP: begin
                  st    <= S_IDLE;
                  held  <= 1'b0;
                  iflag <= 1'b1;
                end
                default: ;
              endcase
            end
          end
        end
      end else if (cmd_go) begin
        cmd_sta <= dat_i[7];
        cmd_sto <= dat_i[6];
        cmd_rd  <= dat_i[5];
        cmd_wr  <= dat_i[4];
        cmd_ack <= dat_i[3];
        phase   <= 2'd0;
        cnt     <= 16'd0;
        bitcnt  <= 4'd0;
        if (dat_i[7]) begin
          st <= S_START;
          al <= 1'b0;
        end else if (dat_i[5] || dat_i[4]) begin
          st <= S_BIT;
        end else begin
          st <= S_STOP;
        end
      end
    end
  end

endmodule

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

  typedef enum logic [2:0] {S_IDLE, S_START, S_BYTE, S_ACK, S_STOP} state_t;

  state_t      st;
  logic [1:0]  q;
  logic [2:0]  bitcnt;
  logic [15:0] prer;
  logic [15:0] pcnt;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        rxack, busy, al, tip, ifl, held;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        scl_prev, sda_prev;
  logic        accept, adv, lost, start_evt, stop_evt, arb_chk;
  logic [7:0]  rv;

  // ---------------- combinational helpers ----------------
  always_comb begin
    accept     = cyc_i && stb_i && !ack_o;
    start_evt  = scl_i && scl_prev && !sda_i && sda_prev;
    stop_evt   = scl_i && scl_prev && sda_i && !sda_prev;
  end

  always_comb begin
    adv = (st != S_IDLE) && (pcnt == prer) && ((q != 2'd1) || scl_i);
  end

  always_comb begin
    arb_chk = ((st == S_BYTE) && cmd_wr) || ((st == S_ACK) && cmd_rd);
    lost = (st != S_IDLE) &&
           ((st != S_STOP && stop_evt) ||
            (adv && (q == 2'd2) && arb_chk && sda_o && !sda_i));
  end

  always_comb begin
    case (adr_i)
      3'd0:    rv = prer[7:0];
      3'd1:    rv = prer[15:8];
      3'd2:    rv = {en, ien, 6'b000000};
      3'd3:    rv = rxr;
      3'd4:    rv = {rxack, busy, al, 3'b000, tip, ifl};
      default: rv = 8'h00;
    endcase
  end

  always_comb begin
    inta_o = ifl & ien;
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      dat_o    <= 8'h00;
      ack_o    <= 1'b0;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
      st       <= S_IDLE;
      q        <= 2'd0;
      bitcnt   <= 3'd0;
      pcnt     <= 16'd0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      ifl      <= 1'b0;
      held     <= 1'b0;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
    end else begin
      scl_prev <= scl_i;
      sda_prev <= sda_i;
      ack_o    <= accept;
      if (accept) dat_o <= rv;

      // bus activity monitor for BUSY
      if (start_evt)
        busy <= 1'b1;
      else if (stop_evt)
        busy <= 1'b0;

      // prescale timer: each quarter phase lasts P = PRER+1 cycles
      if (st == S_IDLE || adv)
        pcnt <= 16'd0;
      else if (pcnt != prer)
        pcnt <= pcnt + 16'd1;

      // ---------- register access ----------
      if (accept && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: begin
            if (dat_i[0]) ifl <= 1'b0;
            if (en && (st == S_IDLE) && (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
              cmd_sta <= dat_i[7];
              cmd_sto <= dat_i[6];
              cmd_rd  <= dat_i[5];
              cmd_wr  <= dat_i[4];
              cmd_ack <= dat_i[3];
              bitcnt  <= 3'd0;
              if (dat_i[7]) begin
                al  <= 1'b0;
                st  <= S_START;
                tip <= 1'b1;
                sda_o <= 1'b1;
                if (held) begin
                  q     <= 2'd0;
                  scl_o <= 1'b0;
                end else begin
                  q     <= 2'd1;
                  scl_o <= 1'b1;
                end
              end else if (dat_i[5] | dat_i[4]) begin
                st    <= S_BYTE;
                q     <= 2'd0;
                tip   <= 1'b1;
                scl_o <= 1'b0;
                sda_o <= dat_i[4] ? txr[7] : 1'b1;
              end else begin
                // STO alone
                if (held) begin
                  st    <= S_STOP;
                  q     <= 2'd0;
                  tip   <= 1'b1;
                  scl_o <= 1'b0;
                  sda_o <= 1'b0;
                end else begin
                  ifl <= 1'b1;
                end
              end
            end
          end
          default: ;
        endcase
      end

      // ---------- bit engine ----------
      if (lost) begin
        st    <= S_IDLE;
        al    <= 1'b1;
        ifl   <= 1'b1;
        tip   <= 1'b0;
        held  <= 1'b0;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
      end else if (adv) begin
        case (st)
          S_START: begin
            case (q)
              2'd0: begin
                q     <= 2'd1;
                scl_o <= 1'b1;
              end
              2'd1: begin
                q <= 2'd2;
              end
              2'd2: begin
                q     <= 2'd3;
                sda_o <= 1'b0;   // START condition
              end
              default: begin
                st     <= S_BYTE;
                q      <= 2'd0;
                bitcnt <= 3'd0;
                scl_o  <= 1'b0;
                sda_o  <= cmd_wr ? txr[7] : 1'b1;
              end
            endcase
          end

          S_BYTE: begin
            case (q)
              2'd0: begin
                q     <= 2'd1;
                scl_o <= 1'b1;
              end
              2'd1: begin
                q <= 2'd2;
              end
              2'd2: begin
                q     <= 2'd3;
                scl_o <= 1'b0;
                if (cmd_rd) rxr <= {rxr[6:0], sda_i};
              end
              default: begin
                q     <= 2'd0;
                scl_o <= 1'b0;
                if (bitcnt == 3'd7) begin
                  st    <= S_ACK;
                  sda_o <= cmd_rd ? cmd_ack : 1'b1;
                end else begin
                  bitcnt <= bitcnt + 3'd1;
                  sda_o  <= cmd_wr ? txr[3'd6 - bitcnt] : 1'b1;
                end
              end
            endcase
          end

          S_ACK: begin
            case (q)
              2'd0: begin
                q     <= 2'd1;
                scl_o <= 1'b1;
              end
              2'd1: begin
                q <= 2'd2;
              end
              2'd2: begin
                q     <= 2'd3;
                scl_o <= 1'b0;
                if (!cmd_rd) rxack <= sda_i;
              end
              default: begin
                q     <= 2'd0;
                scl_o <= 1'b0;
                if (cmd_sto) begin
                  st    <= S_STOP;
                  sda_o <= 1'b0;
                end else begin
                  st   <= S_IDLE;
                  tip  <= 1'b0;
                  ifl  <= 1'b1;
                  held <= 1'b1;
                end
              end
            endcase
          end

          S_STOP: begin
            case (q)
              2'd0: begin
                q     <= 2'd1;
                scl_o <= 1'b1;
              end
              2'd1: begin
                q <= 2'd2;
              end
              2'd2: begin
                q     <= 2'd3;
                sda_o <= 1'b1;   // STOP condition
              end
              default: begin
                st   <= S_IDLE;
                q    <= 2'd0;
                tip  <= 1'b0;
                ifl  <= 1'b1;
                held <= 1'b0;
              end
            endcase
          end

          default: begin
            st <= S_IDLE;
          end
        endcase
      end
    end
  end

endmodule

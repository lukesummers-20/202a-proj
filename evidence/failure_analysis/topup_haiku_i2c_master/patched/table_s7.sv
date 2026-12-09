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
    ST_IDLE, ST_HOLD, ST_START, ST_STOP, ST_WBIT, ST_RBIT, ST_ACKO
  } st_t;

  st_t         st;
  logic [1:0]  q;          // quarter-phase within a bit operation
  logic [3:0]  bcnt;       // bit counter within a byte
  logic        ninth;      // ninth (acknowledge) clock pulse of a byte
  logic [15:0] prer;
  logic [15:0] pcnt;
  logic        en, ien;
  logic [7:0]  txr, rxr, txsh;
  logic        c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, irq;
  logic        prev_scl, prev_sda;

  logic        acc, tick, adv, busy_st, start_det, stop_det, bitv, al_evt, cmd_ok;
  logic [7:0]  rmux;
  logic        scl_c, sda_c;

  // ---------------------------------------------------------------
  // Combinational helpers
  // ---------------------------------------------------------------
  always_comb begin
    acc = cyc_i && stb_i && !ack_o;
    tick = (pcnt == 16'd0);
    adv = tick && ((q != 2'd1) || scl_i);
    busy_st = (st == ST_START) || (st == ST_WBIT) || (st == ST_RBIT) || (st == ST_ACKO);
    bitv = (st == ST_ACKO) ? c_ack : txsh[7];
    start_det = prev_scl && scl_i && prev_sda && !sda_i;
    stop_det  = prev_scl && scl_i && !prev_sda && sda_i;
    al_evt = busy_st && (stop_det ||
             (adv && (q == 2'd2) && ((st == ST_WBIT) || (st == ST_ACKO)) && bitv && !sda_i));
    cmd_ok = en && (dat_i[6] || dat_i[5] || dat_i[4]);
  end

  always_comb begin
    case (adr_i)
      3'd0:    rmux = prer[7:0];
      3'd1:    rmux = prer[15:8];
      3'd2:    rmux = {en, ien, 6'b000000};
      3'd3:    rmux = rxr;
      3'd4:    rmux = {rxack, busy, al, 3'b000, tip, irq};
      default: rmux = 8'h00;
    endcase
  end

  // ---------------------------------------------------------------
  // Bus line drive (combinational from engine state)
  // ---------------------------------------------------------------
  always_comb begin
    scl_c = 1'b1;
    sda_c = 1'b1;
    case (st)
      ST_IDLE: begin
        scl_c = 1'b1; sda_c = 1'b1;
      end
      ST_HOLD: begin
        scl_c = 1'b0; sda_c = 1'b1;
      end
      ST_START: begin
        case (q)
          2'd0:    begin scl_c = 1'b0; sda_c = 1'b1; end
          2'd1:    begin scl_c = 1'b1; sda_c = 1'b1; end
          2'd2:    begin scl_c = 1'b1; sda_c = 1'b0; end
          default: begin scl_c = 1'b0; sda_c = 1'b0; end
        endcase
      end
      ST_STOP: begin
        case (q)
          2'd0:    begin scl_c = 1'b0; sda_c = 1'b0; end
          2'd1:    begin scl_c = 1'b1; sda_c = 1'b0; end
          default: begin scl_c = 1'b1; sda_c = 1'b1; end
        endcase
      end
      ST_WBIT, ST_ACKO: begin
        case (q)
          2'd0:    begin scl_c = 1'b0; sda_c = bitv; end
          2'd1:    begin scl_c = 1'b1; sda_c = bitv; end
          2'd2:    begin scl_c = 1'b1; sda_c = bitv; end
          default: begin scl_c = 1'b0; sda_c = bitv; end
        endcase
      end
      ST_RBIT: begin
        case (q)
          2'd0:    begin scl_c = 1'b0; sda_c = 1'b1; end
          2'd1:    begin scl_c = 1'b1; sda_c = 1'b1; end
          2'd2:    begin scl_c = 1'b1; sda_c = 1'b1; end
          default: begin scl_c = 1'b0; sda_c = 1'b1; end
        endcase
      end
      default: begin
        scl_c = 1'b1; sda_c = 1'b1;
      end
    endcase
  end

  always_comb begin
    scl_o  = scl_c;
    sda_o  = sda_c;
    inta_o = irq & ien;
  end

  // ---------------------------------------------------------------
  // Sequential logic
  // ---------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= ST_IDLE;
      q        <= 2'd0;
      bcnt     <= 4'd0;
      ninth    <= 1'b0;
      prer     <= 16'hFFFF;
      pcnt     <= 16'd0;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      txsh     <= 8'h00;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      irq      <= 1'b0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      pcnt     <= (tick || st == ST_IDLE || st == ST_HOLD || (q == 2'd1 && !scl_i)) ? prer : (pcnt - 16'd1);

      // Bus START / STOP monitor
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // Register bus access
      if (acc) begin
        dat_o <= rmux;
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
              if (dat_i[0])
                irq <= 1'b0;
              if (cmd_ok) begin
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                tip   <= 1'b1;
                q     <= 2'd0;
                bcnt  <= 4'd0;
                ninth <= 1'b0;
                txsh  <= txr;
                if (dat_i[7])
                  al <= 1'b0;
                if (dat_i[7])
                  st <= ST_START;
                else if (dat_i[4])
                  st <= ST_WBIT;
                else if (dat_i[5])
                  st <= ST_RBIT;
                else
                  st <= ST_STOP;
              end
            end
            default: ;
          endcase
        end
      end

      // Sampling of SDA while clock is high (receive bits / acknowledge)
      if (busy_st && adv && (q == 2'd2) && (st == ST_RBIT) && !al_evt) begin
        if (ninth)
          rxack <= sda_i;
        else
          rxr <= {rxr[6:0], sda_i};
      end

      // Command engine
      if (al_evt) begin
        st  <= ST_IDLE;
        al  <= 1'b1;
        irq <= 1'b1;
        tip <= 1'b0;
        q   <= 2'd0;
      end else if ((busy_st || st == ST_STOP) && adv) begin
        if (q != 2'd3) begin
          q <= q + 2'd1;
        end else begin
          q <= 2'd0;
          case (st)
            ST_START: begin
              if (c_wr)
                st <= ST_WBIT;
              else if (c_rd)
                st <= ST_RBIT;
              else if (c_sto)
                st <= ST_STOP;
              else begin
                st  <= ST_HOLD;
                tip <= 1'b0;
                irq <= 1'b1;
              end
            end
            ST_WBIT: begin
              if (bcnt == 4'd7) begin
                st    <= ST_RBIT;
                ninth <= 1'b1;
              end else begin
                bcnt <= bcnt + 4'd1;
                txsh <= {txsh[6:0], 1'b0};
              end
            end
            ST_RBIT: begin
              if (ninth) begin
                ninth <= 1'b0;
                if (c_sto)
                  st <= ST_STOP;
                else begin
                  st  <= ST_HOLD;
                  tip <= 1'b0;
                  irq <= 1'b1;
                end
              end else if (bcnt == 4'd7) begin
                st <= ST_ACKO;
              end else begin
                bcnt <= bcnt + 4'd1;
              end
            end
            ST_ACKO: begin
              if (c_sto)
                st <= ST_STOP;
              else begin
                st  <= ST_HOLD;
                tip <= 1'b0;
                irq <= 1'b1;
              end
            end
            ST_STOP: begin
              st  <= ST_IDLE;
              tip <= 1'b0;
              irq <= 1'b1;
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule

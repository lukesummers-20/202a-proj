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

  typedef enum logic [4:0] {
    IDLE, HOLD,
    SR0, SR1, SS0, SS1,
    DW0, DW1, DW2, DW3,
    DR0, DR1, DR2, DR3,
    AW0, AW1, AW2, AW3,
    AR0, AR1, AR2, AR3,
    PO0, PO1, PO2
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  rsh;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        iflag, tip, al, busy, rxack;
  logic [15:0] pcnt;
  logic [2:0]  bcnt;
  logic        sda_hold, sda_q;
  logic        tick, stretch, idle_hold;
  logic        active_hi, lost_low, lost_stop, lost;
  logic [7:0]  sr_val;

  assign tick      = (pcnt == prer);
  assign idle_hold = (st == IDLE) || (st == HOLD);
  assign stretch   = (st != IDLE) && scl_o && !scl_i;
  assign sr_val    = {rxack, busy, al, 3'b000, tip, iflag};

  // Line drive outputs decoded from the state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      IDLE:    begin scl_o = 1'b1; sda_o = 1'b1;     end
      HOLD:    begin scl_o = 1'b0; sda_o = sda_hold; end
      SR0:     begin scl_o = 1'b0; sda_o = 1'b1;     end
      SR1:     begin scl_o = 1'b1; sda_o = 1'b1;     end
      SS0:     begin scl_o = 1'b1; sda_o = 1'b0;     end
      SS1:     begin scl_o = 1'b0; sda_o = 1'b0;     end
      DW0:     begin scl_o = 1'b0; sda_o = sda_hold; end
      DW1:     begin scl_o = 1'b0; sda_o = txr[7];   end
      DW2:     begin scl_o = 1'b1; sda_o = txr[7];   end
      DW3:     begin scl_o = 1'b1; sda_o = txr[7];   end
      DR0:     begin scl_o = 1'b0; sda_o = sda_hold; end
      DR1:     begin scl_o = 1'b0; sda_o = 1'b1;     end
      DR2:     begin scl_o = 1'b1; sda_o = 1'b1;     end
      DR3:     begin scl_o = 1'b1; sda_o = 1'b1;     end
      AW0:     begin scl_o = 1'b0; sda_o = sda_hold; end
      AW1:     begin scl_o = 1'b0; sda_o = 1'b1;     end
      AW2:     begin scl_o = 1'b1; sda_o = 1'b1;     end
      AW3:     begin scl_o = 1'b1; sda_o = 1'b1;     end
      AR0:     begin scl_o = 1'b0; sda_o = sda_hold; end
      AR1:     begin scl_o = 1'b0; sda_o = c_ack;    end
      AR2:     begin scl_o = 1'b1; sda_o = c_ack;    end
      AR3:     begin scl_o = 1'b1; sda_o = c_ack;    end
      PO0:     begin scl_o = 1'b0; sda_o = 1'b0;     end
      PO1:     begin scl_o = 1'b1; sda_o = 1'b0;     end
      PO2:     begin scl_o = 1'b1; sda_o = 1'b1;     end
      default: begin scl_o = 1'b1; sda_o = 1'b1;     end
    endcase
  end

  // Arbitration loss detection
  always_comb begin
    active_hi  = (st == DW2) || (st == DW3) || (st == DR2) || (st == DR3) ||
                 (st == AW2) || (st == AW3) || (st == AR2) || (st == AR3);
    lost_low   = ((st == DW2) || (st == DW3) || (st == AR2) || (st == AR3)) &&
                 scl_i && sda_o && !sda_i;
    lost_stop  = active_hi && scl_i && sda_i && !sda_q;
    lost       = lost_low || lost_stop;
  end

  // Interrupt output
  always_comb begin
    inta_o = iflag & ctr[6];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= IDLE;
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rsh      <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      iflag    <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      pcnt     <= 16'd0;
      bcnt     <= 3'd0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      sda_hold <= 1'b1;
      sda_q    <= 1'b1;
    end else begin
      sda_hold <= sda_o;
      sda_q    <= sda_i;
      ack_o    <= cyc_i & stb_i & ~ack_o;

      // Bus access
      if (cyc_i & stb_i & ~ack_o) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= ctr;
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= sr_val;
          default: dat_o <= 8'h00;
        endcase
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b000000};
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0]) iflag <= 1'b0;
              if (idle_hold && ctr[7] && (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                tip   <= 1'b1;
                bcnt  <= 3'd0;
                if (dat_i[7]) begin
                  al <= 1'b0;
                  st <= (st == HOLD) ? SR0 : SR1;
                end else if (dat_i[4]) begin
                  st <= DW0;
                end else if (dat_i[5]) begin
                  st <= DR0;
                end else begin
                  st <= PO0;
                end
              end
            end
            default: ;
          endcase
        end
      end

      // Command sequencer
      if (lost) begin
        st   <= IDLE;
        tip  <= 1'b0;
        al   <= 1'b1;
        iflag <= 1'b1;
        bcnt <= 3'd0;
      end else if (tick) begin
        case (st)
          SR0: st <= SR1;
          SR1: st <= SS0;
          SS0: st <= SS1;
          SS1: st <= c_wr ? DW0 : DR0;

          DW0: st <= DW1;
          DW1: st <= DW2;
          DW2: st <= DW3;
          DW3: begin
            txr <= {txr[6:0], 1'b0};
            if (bcnt == 3'd7) begin
              bcnt <= 3'd0;
              st   <= AW0;
            end else begin
              bcnt <= bcnt + 3'd1;
              st   <= DW0;
            end
          end

          AW0: st <= AW1;
          AW1: st <= AW2;
          AW2: st <= AW3;
          AW3: begin
            rxack <= sda_i;
            if (c_sto) begin
              st <= PO0;
            end else begin
              st    <= HOLD;
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
          end

          DR0: st <= DR1;
          DR1: st <= DR2;
          DR2: st <= DR3;
          DR3: begin
            rsh <= {rsh[6:0], sda_i};
            if (bcnt == 3'd7) begin
              rxr  <= {rsh[6:0], sda_i};
              bcnt <= 3'd0;
              st   <= AR0;
            end else begin
              bcnt <= bcnt + 3'd1;
              st   <= DR0;
            end
          end

          AR0: st <= AR1;
          AR1: st <= AR2;
          AR2: st <= AR3;
          AR3: begin
            if (c_sto) begin
              st <= PO0;
            end else begin
              st    <= HOLD;
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
          end

          PO0: st <= PO1;
          PO1: st <= PO2;
          PO2: begin
            st    <= IDLE;
            tip   <= 1'b0;
            iflag <= 1'b1;
          end

          default: ;
        endcase
      end

      // Bus busy tracking (START / STOP on the bus)
      if (scl_i && sda_q && !sda_i)
        busy <= 1'b1;
      else if (scl_i && !sda_q && sda_i)
        busy <= 1'b0;

      // Prescaler: counts P = PRER+1 clocks; held at zero while idle/held
      // or while the clock line is stretched low during a high phase
      if (tick || idle_hold || stretch)
        pcnt <= 16'd0;
      else
        pcnt <= pcnt + 16'd1;
    end
  end

endmodule

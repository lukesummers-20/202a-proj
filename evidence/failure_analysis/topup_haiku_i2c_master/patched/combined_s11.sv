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
    S_IDLE    = 4'd0,
    S_PRE     = 4'd1,   // scl low, sda released (pre-START / pre-STOP)
    S_STA_HI  = 4'd2,   // scl high, sda released (START setup)
    S_STA_LO  = 4'd3,   // scl high, sda low (START condition)
    S_BYTE    = 4'd4,   // bit slots (8 data + ninth ack slot)
    S_LOWH    = 4'd5,   // scl low hold after a byte
    S_STO_LO  = 4'd6,   // scl low, sda low
    S_STO_HI  = 4'd7,   // scl high, sda low
    S_STO_REL = 4'd8    // scl high, sda released (STOP condition)
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [15:0] tmr;
  logic        en, ien;
  logic [7:0]  txr, rxr, tx_sh, rx_sh;
  logic        rxack, busy, al, tip, ifl, holding;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic [1:0]  qs;
  logic [3:0]  bi;
  logic        sda_prev;

  logic accept, tick, hi_wait, adv, sdaval, chk;
  logic bus_start, bus_stop, stop_en, lost_bit, lost_stop, lost;

  always_comb begin
    accept    = cyc_i & stb_i & ~ack_o;
    tick      = (tmr == prer);
    hi_wait   = (st == S_STA_HI) || (st == S_STO_HI) || ((st == S_BYTE) && (qs == 2'd2));
    adv       = tick & (~hi_wait | scl_i);
    bus_start = scl_i & sda_prev & ~sda_i;
    bus_stop  = scl_i & ~sda_prev & sda_i;

    if (cmd_wr && (bi != 4'd8))
      sdaval = tx_sh[7];
    else if (cmd_rd && (bi == 4'd8))
      sdaval = cmd_ack;
    else
      sdaval = 1'b1;

    chk       = (cmd_wr && (bi != 4'd8)) || (cmd_rd && (bi == 4'd8));
    lost_bit  = (st == S_BYTE) && (qs == 2'd3) && tick && chk && sdaval && ~sda_i;
    stop_en   = (st == S_STA_HI) || (st == S_STA_LO) || (st == S_BYTE) || (st == S_LOWH);
    lost_stop = stop_en && bus_stop;
    lost      = lost_bit | lost_stop;
  end

  assign inta_o = ifl & ien;

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      prer     <= 16'hFFFF;
      tmr      <= 16'd0;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'd0;
      rxr      <= 8'd0;
      tx_sh    <= 8'd0;
      rx_sh    <= 8'd0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      ifl      <= 1'b0;
      holding  <= 1'b0;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      qs       <= 2'd0;
      bi       <= 4'd0;
      sda_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'd0;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
    end else begin
      sda_prev <= sda_i;
      ack_o    <= accept;

      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // Register bus access
      if (accept) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= {en, ien, 6'd0};
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= {rxack, busy, al, 3'd0, tip, ifl};
          default: dat_o <= 8'd0;
        endcase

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
                ifl <= 1'b0;
              if (en && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                cmd_sta <= dat_i[7];
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                tx_sh   <= txr;
                tip     <= dat_i[5] | dat_i[4];
                tmr     <= 16'd0;
                qs      <= 2'd0;
                bi      <= 4'd0;
                if (dat_i[7]) begin
                  al <= 1'b0;
                  if (holding) begin
                    st    <= S_PRE;
                    scl_o <= 1'b0;
                    sda_o <= 1'b1;
                  end else begin
                    st    <= S_STA_HI;
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                  end
                end else if (dat_i[5] | dat_i[4]) begin
                  st    <= S_BYTE;
                  scl_o <= 1'b0;
                end else begin
                  st    <= S_PRE;
                  scl_o <= 1'b0;
                  sda_o <= 1'b1;
                end
              end
            end
            default: ;
          endcase
        end
      end

      // Arbitration loss: release both lines and abandon the command
      if (lost) begin
        st      <= S_IDLE;
        scl_o   <= 1'b1;
        sda_o   <= 1'b1;
        holding <= 1'b0;
        tip     <= 1'b0;
        al      <= 1'b1;
        ifl     <= 1'b1;
      end else if (st != S_IDLE) begin
        if (adv || (hi_wait && !scl_i))
          tmr <= 16'd0;
        else if (!tick)
          tmr <= tmr + 16'd1;

        case (st)
          S_PRE: begin
            if (adv) begin
              if (cmd_sta) begin
                st    <= S_STA_HI;
                scl_o <= 1'b1;
              end else begin
                st    <= S_STO_LO;
                sda_o <= 1'b0;
              end
            end
          end

          S_STA_HI: begin
            if (adv) begin
              st    <= S_STA_LO;
              sda_o <= 1'b0;
            end
          end

          S_STA_LO: begin
            if (adv) begin
              st    <= S_BYTE;
              qs    <= 2'd0;
              bi    <= 4'd0;
              scl_o <= 1'b0;
            end
          end

          S_BYTE: begin
            case (qs)
              2'd0: begin
                if (adv) begin
                  qs    <= 2'd1;
                  sda_o <= sdaval;
                end
              end
              2'd1: begin
                if (adv) begin
                  qs    <= 2'd2;
                  scl_o <= 1'b1;
                end
              end
              2'd2: begin
                if (adv)
                  qs <= 2'd3;
              end
              default: begin // qs == 3
                if (adv) begin
                  if (bi != 4'd8) begin
                    qs    <= 2'd0;
                    bi    <= bi + 4'd1;
                    scl_o <= 1'b0;
                    if (cmd_wr)
                      tx_sh <= {tx_sh[6:0], 1'b0};
                    if (cmd_rd)
                      rx_sh <= {rx_sh[6:0], sda_i};
                  end else begin
                    st    <= S_LOWH;
                    scl_o <= 1'b0;
                    if (cmd_wr)
                      rxack <= sda_i;
                    if (cmd_rd)
                      rxr <= rx_sh;
                  end
                end
              end
            endcase
          end

          S_LOWH: begin
            if (adv) begin
              if (cmd_sto) begin
                st    <= S_STO_LO;
                sda_o <= 1'b0;
              end else begin
                st      <= S_IDLE;
                holding <= 1'b1;
                tip     <= 1'b0;
                ifl     <= 1'b1;
              end
            end
          end

          S_STO_LO: begin
            if (adv) begin
              st    <= S_STO_HI;
              scl_o <= 1'b1;
            end
          end

          S_STO_HI: begin
            if (adv) begin
              st    <= S_STO_REL;
              sda_o <= 1'b1;
            end
          end

          S_STO_REL: begin
            if (adv) begin
              st      <= S_IDLE;
              holding <= 1'b0;
              tip     <= 1'b0;
              ifl     <= 1'b1;
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule

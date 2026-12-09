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
    S_IDLE, S_WAIT, S_STA_LO, S_STA_HI1, S_STA_HI2, S_STA_LO2,
    S_B0, S_B1, S_BH, S_B3, S_STO_LO, S_STO_HI1, S_STO_HI2
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr, rxr, tsh;
  logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        tip, al, ifl, rxack, busy;
  logic        scl_i_q, sda_i_q;
  logic [15:0] cnt;
  logic [3:0]  bc;
  logic [7:0]  rmux;
  logic        access, en, hi_state, qend, start_det, stop_det;
  logic        arb_data, arb_stop, sto_state, bit_sda;

  assign access    = cyc_i & stb_i & ~ack_o;
  assign en        = ctr[7];
  assign hi_state  = (st == S_STA_HI1) || (st == S_STA_HI2) || (st == S_BH) ||
                     (st == S_STO_HI1) || (st == S_STO_HI2);
  assign qend      = (cnt == prer) && (!hi_state || scl_i);
  assign start_det = scl_i & scl_i_q & sda_i_q & ~sda_i;
  assign stop_det  = scl_i & scl_i_q & ~sda_i_q & sda_i;
  assign sto_state = (st == S_STO_LO) || (st == S_STO_HI1) || (st == S_STO_HI2);
  assign arb_data  = (st == S_BH) && qend &&
                     ((cmd_wr && (bc != 4'd8) && tsh[7]) ||
                      (cmd_rd && (bc == 4'd8) && cmd_ack)) && ~sda_i;
  assign arb_stop  = stop_det && (st != S_IDLE) && (st != S_WAIT) && ~sto_state;
  assign inta_o    = ifl & ctr[6];
  assign bit_sda   = (bc != 4'd8) ? (cmd_wr ? tsh[7] : 1'b1) : (cmd_wr ? 1'b1 : ~cmd_ack);

  // Read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rmux = prer[7:0];
      3'd1:    rmux = prer[15:8];
      3'd2:    rmux = {ctr[7:6], 6'b000000};
      3'd3:    rmux = rxr;
      3'd4:    rmux = {rxack, busy, al, 3'b000, tip, ifl};
      default: rmux = 8'h00;
    endcase
  end

  // Bus line outputs
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      S_IDLE:    begin scl_o = 1'b1; sda_o = 1'b1; end
      S_WAIT:    begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STA_LO:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_STA_HI1: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_STA_HI2: begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STA_LO2: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_B0, S_B1, S_B3: begin scl_o = 1'b0; sda_o = bit_sda; end
      S_BH:      begin scl_o = 1'b1; sda_o = bit_sda; end
      S_STO_LO:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STO_HI1: begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STO_HI2: begin scl_o = 1'b1; sda_o = 1'b1; end
      default:   begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      ctr     <= 8'h00;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      tsh     <= 8'h00;
      cmd_sto <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_wr  <= 1'b0;
      cmd_ack <= 1'b0;
      tip     <= 1'b0;
      al      <= 1'b0;
      ifl     <= 1'b0;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      cnt     <= 16'd0;
      bc      <= 4'd0;
      st      <= S_IDLE;
      scl_i_q <= 1'b1;
      sda_i_q <= 1'b1;
    end else begin
      ack_o   <= access;
      scl_i_q <= scl_i;
      sda_i_q <= sda_i;

      if (start_det)      busy <= 1'b1;
      else if (stop_det)  busy <= 1'b0;

      // Register access
      if (access) begin
        dat_o <= rmux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b000000};
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0]) ifl <= 1'b0;
              if (en && (st == S_IDLE || st == S_WAIT) &&
                  (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                tsh     <= txr;
                if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                if (dat_i[7]) begin
                  al <= 1'b0;
                  st <= (st == S_WAIT) ? S_STA_LO : S_STA_HI1;
                end else if (dat_i[5] | dat_i[4]) begin
                  st <= S_B0;
                end else if (st == S_WAIT) begin
                  st <= S_STO_LO;
                end else begin
                  ifl <= 1'b1;  // STOP alone while idle: nothing to do
                end
              end
            end
            default: ;
          endcase
        end
      end

      // Bit sampling
      if (qend && st == S_BH) begin
        if (cmd_rd && (bc != 4'd8)) rxr   <= {rxr[6:0], sda_i};
        if (cmd_wr && (bc == 4'd8)) rxack <= sda_i;
      end

      // Command sequencer
      if (qend) begin
        case (st)
          S_STA_LO:  st <= S_STA_HI1;
          S_STA_HI1: st <= S_STA_HI2;
          S_STA_HI2: st <= S_STA_LO2;
          S_STA_LO2: begin
            if (cmd_wr || cmd_rd) st <= S_B0;
            else if (cmd_sto)     st <= S_STO_LO;
            else begin
              st  <= S_WAIT;
              tip <= 1'b0;
              ifl <= 1'b1;
            end
          end
          S_B0: st <= S_B1;
          S_B1: st <= S_BH;
          S_BH: st <= S_B3;
          S_B3: begin
            tsh <= {tsh[6:0], 1'b0};
            if (bc == 4'd8) begin
              bc <= 4'd0;
              if (cmd_sto) st <= S_STO_LO;
              else begin
                st  <= S_WAIT;
                tip <= 1'b0;
                ifl <= 1'b1;
              end
            end else begin
              bc <= bc + 4'd1;
              st <= S_B0;
            end
          end
          S_STO_LO:  st <= S_STO_HI1;
          S_STO_HI1: st <= S_STO_HI2;
          S_STO_HI2: begin
            st  <= S_IDLE;
            tip <= 1'b0;
            ifl <= 1'b1;
          end
          default: ;
        endcase
      end

      // Phase counter (held while waiting for clock stretching)
      if (qend || st == S_IDLE || st == S_WAIT)
        cnt <= 16'd0;
      else if (!hi_state || scl_i)
        cnt <= cnt + 16'd1;

      // Arbitration loss (highest priority, abandons command)
      if (arb_data || arb_stop) begin
        st  <= S_IDLE;
        tip <= 1'b0;
        al  <= 1'b1;
        ifl <= 1'b1;
        bc  <= 4'd0;
      end
    end
  end

endmodule

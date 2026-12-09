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
    ST_IDLE, ST_START, ST_WBIT, ST_WACK, ST_RBIT, ST_RACK, ST_STOP
  } state_t;

  state_t      st;
  logic [1:0]  q;
  logic [15:0] pcnt;
  logic [2:0]  bitcnt;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, tx_lat;
  logic        iflag, al, tip, busy, rxack;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        holding, sda_hold;
  logic        prev_scl, prev_sda;
  logic        cur_scl, cur_sda;
  logic        acc, cr_wr, cmd_go, adv;
  logic        start_det, stop_det, al_set, stop_lost;
  logic [7:0]  rd_val;

  // ---------------------------------------------------------------
  // Access decode
  // ---------------------------------------------------------------
  assign acc    = cyc_i && stb_i && !ack_o;
  assign cr_wr  = acc && we_i && (adr_i == 3'd4);
  assign cmd_go = cr_wr && en && (dat_i[6] || dat_i[5] || dat_i[4]) && (st == ST_IDLE);

  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {en, ien, 6'b0};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_val = 8'h00;
    endcase
  end

  // ---------------------------------------------------------------
  // Bus line drive (combinational from state register)
  // ---------------------------------------------------------------
  always_comb begin
    cur_scl = 1'b1;
    cur_sda = 1'b1;
    case (st)
      ST_IDLE: begin
        cur_scl = ~holding;
        cur_sda = holding ? sda_hold : 1'b1;
      end
      ST_START: begin
        cur_scl = (q == 2'd0) ? ~holding : ((q == 2'd1) || (q == 2'd2));
        cur_sda = (q == 2'd0) || (q == 2'd1);
      end
      ST_WBIT: begin
        cur_scl = (q == 2'd1) || (q == 2'd2);
        cur_sda = tx_lat[bitcnt];
      end
      ST_WACK, ST_RBIT: begin
        cur_scl = (q == 2'd1) || (q == 2'd2);
        cur_sda = 1'b1;
      end
      ST_RACK: begin
        cur_scl = (q == 2'd1) || (q == 2'd2);
        cur_sda = cmd_ack;
      end
      ST_STOP: begin
        cur_scl = (q != 2'd0);
        cur_sda = (q == 2'd3);
      end
      default: begin
        cur_scl = 1'b1;
        cur_sda = 1'b1;
      end
    endcase
  end

  assign scl_o  = cur_scl;
  assign sda_o  = cur_sda;
  assign inta_o = iflag & ien;

  // ---------------------------------------------------------------
  // Bus monitor
  // ---------------------------------------------------------------
  assign adv       = !cur_scl || scl_i;
  assign start_det = prev_scl && scl_i && prev_sda && !sda_i;
  assign stop_det  = prev_scl && scl_i && !prev_sda && sda_i;

  // Arbitration loss
  assign al_set    = (st == ST_WBIT || st == ST_RACK) && (q == 2'd2) && adv &&
                     (pcnt == prer) && cur_sda && !sda_i;
  assign stop_lost = (st != ST_IDLE) && (st != ST_STOP) && stop_det;

  // ---------------------------------------------------------------
  // Sequential logic
  // ---------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst) begin
      prer      <= 16'hFFFF;
      en        <= 1'b0;
      ien       <= 1'b0;
      txr       <= 8'h00;
      rxr       <= 8'h00;
      tx_lat    <= 8'h00;
      dat_o     <= 8'h00;
      ack_o     <= 1'b0;
      iflag     <= 1'b0;
      al        <= 1'b0;
      tip       <= 1'b0;
      busy      <= 1'b0;
      rxack     <= 1'b0;
      cmd_sta   <= 1'b0;
      cmd_sto   <= 1'b0;
      cmd_rd    <= 1'b0;
      cmd_wr    <= 1'b0;
      cmd_ack   <= 1'b0;
      holding   <= 1'b0;
      sda_hold  <= 1'b1;
      prev_scl  <= 1'b1;
      prev_sda  <= 1'b1;
      st        <= ST_IDLE;
      q         <= 2'd0;
      pcnt      <= 16'd0;
      bitcnt    <= 3'd0;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      sda_hold <= cur_sda;
      ack_o    <= acc;
      if (acc) dat_o <= rd_val;

      // Register writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          default: ;
        endcase
      end
      if (cr_wr && dat_i[0]) iflag <= 1'b0;          // IACK
      if (cr_wr && en && dat_i[7]) al <= 1'b0;       // STA clears AL

      // Command acceptance
      if (cmd_go) begin
        cmd_sta <= dat_i[7];
        cmd_sto <= dat_i[6];
        cmd_rd  <= dat_i[5];
        cmd_wr  <= dat_i[4];
        cmd_ack <= dat_i[3];
        tx_lat  <= txr;
        tip     <= 1'b1;
        q       <= 2'd0;
        pcnt    <= 16'd0;
        bitcnt  <= 3'd7;
        if (dat_i[7])      st <= ST_START;
        else if (dat_i[4]) st <= ST_WBIT;
        else if (dat_i[5]) st <= ST_RBIT;
        else               st <= ST_STOP;
      end else if (st != ST_IDLE) begin
        // Slot timing
        if (adv) begin
          if (pcnt == prer) begin
            pcnt <= 16'd0;
            if (q != 2'd3) begin
              q <= q + 2'd1;
            end else begin
              q <= 2'd0;
              case (st)
                ST_START: begin
                  st     <= cmd_wr ? ST_WBIT : ST_RBIT;
                  bitcnt <= 3'd7;
                end
                ST_WBIT: begin
                  if (bitcnt == 3'd0) st <= ST_WACK;
                  else bitcnt <= bitcnt - 3'd1;
                end
                ST_RBIT: begin
                  if (bitcnt == 3'd0) st <= ST_RACK;
                  else bitcnt <= bitcnt - 3'd1;
                end
                ST_WACK, ST_RACK: begin
                  if (cmd_sto) st <= ST_STOP;
                  else begin
                    st      <= ST_IDLE;
                    holding <= 1'b1;
                    tip     <= 1'b0;
                    iflag   <= 1'b1;
                  end
                end
                ST_STOP: begin
                  st      <= ST_IDLE;
                  holding <= 1'b0;
                  tip     <= 1'b0;
                  iflag   <= 1'b1;
                end
                default: ;
              endcase
            end
          end else begin
            pcnt <= pcnt + 16'd1;
          end
        end
        // Sampling at end of high phase
        if (adv && (pcnt == prer) && (q == 2'd2)) begin
          case (st)
            ST_WACK: rxack <= sda_i;
            ST_RBIT: rxr   <= {rxr[6:0], sda_i};
            default: ;
          endcase
        end
      end

      // Arbitration loss (overrides engine updates)
      if (al_set || stop_lost) begin
        al      <= 1'b1;
        iflag   <= 1'b1;
        tip     <= 1'b0;
        st      <= ST_IDLE;
        holding <= 1'b0;
      end

      // Bus busy tracking
      if (start_det) busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;
    end
  end

endmodule

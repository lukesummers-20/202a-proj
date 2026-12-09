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
    S_IDLE,
    S_ST_SDA_REL,
    S_ST_SCL_REL,
    S_ST_SDA_LOW,
    S_ST_SCL_LOW,
    S_B_LOW,
    S_B_SET,
    S_B_RISE,
    S_B_HIGH,
    S_P_SDA_LOW,
    S_P_SCL_HIGH
  } state_t;

  state_t state;

  logic [15:0] prer;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr, shreg;
  logic        cmd_wr, cmd_rd, cmd_sto, cmd_ack;
  logic [3:0]  bitcnt;
  logic [16:0] cnt;
  logic        tip, ifl, al, busy, rxack;
  logic        sda_prev, scl_prev;

  logic [16:0] load;
  logic [7:0]  sr_val, rd_val;
  logic        acc, wait_hi, tick, bitval, drive1;
  logic        stop_cond, start_cond, al_ev, new_cmd;

  always_comb begin
    load    = {1'b0, prer} + 17'd1;
    sr_val  = {rxack, busy, al, 3'b000, tip, ifl};
    acc     = cyc_i & stb_i & ~ack_o;
    new_cmd = dat_i[4] | dat_i[5] | dat_i[6];
    wait_hi = (state == S_ST_SCL_REL) || (state == S_B_RISE) || (state == S_P_SCL_HIGH);
    tick    = (cnt == 17'd0) && (!wait_hi || scl_i);

    if (bitcnt < 4'd8) bitval = cmd_wr ? shreg[7] : 1'b1;
    else               bitval = cmd_wr ? 1'b1 : cmd_ack;

    drive1 = (cmd_wr && (bitcnt < 4'd8)) || (cmd_rd && (bitcnt == 4'd8) && cmd_ack);

    stop_cond  = sda_i & ~sda_prev & scl_i & scl_prev;
    start_cond = ~sda_i & sda_prev & scl_i & scl_prev;

    al_ev = 1'b0;
    if (state != S_IDLE) begin
      if ((state == S_B_RISE || state == S_B_HIGH) && scl_i && sda_o && !sda_i && drive1)
        al_ev = 1'b1;
      if (stop_cond && state != S_P_SDA_LOW && state != S_P_SCL_HIGH)
        al_ev = 1'b1;
    end

    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {ctr_en, ctr_ien, 6'b000000};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = sr_val;
      default: rd_val = 8'h00;
    endcase

    inta_o = ifl & ctr_ien;
  end

  always_ff @(posedge clk) begin
    sda_prev <= sda_i;
    scl_prev <= scl_i;

    if (rst) begin
      prer    <= 16'hFFFF;
      ctr_en  <= 1'b0;
      ctr_ien <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shreg   <= 8'h00;
      cmd_wr  <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_sto <= 1'b0;
      cmd_ack <= 1'b0;
      bitcnt  <= 4'd0;
      cnt     <= 17'd0;
      tip     <= 1'b0;
      ifl     <= 1'b0;
      al      <= 1'b0;
      busy    <= 1'b0;
      rxack   <= 1'b0;
      state   <= S_IDLE;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      ack_o <= acc;

      // prescale counter default behaviour
      if (wait_hi && !scl_i) cnt <= load;
      else if (cnt != 17'd0) cnt <= cnt - 17'd1;

      // register reads
      if (acc && !we_i) dat_o <= rd_val;

      // register writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            ctr_en  <= dat_i[7];
            ctr_ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: begin
            if (dat_i[0] && !(new_cmd && !ctr_en)) ifl <= 1'b0;
            if (new_cmd && ctr_en && state == S_IDLE) begin
              cmd_wr  <= dat_i[4];
              cmd_rd  <= dat_i[5];
              cmd_sto <= dat_i[6];
              cmd_ack <= dat_i[3];
              shreg   <= txr;
              cnt     <= load;
              tip     <= dat_i[4] | dat_i[5];
              if (dat_i[7]) begin
                al     <= 1'b0;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
                state  <= S_ST_SDA_REL;
              end else if (dat_i[4] | dat_i[5]) begin
                bitcnt <= 4'd0;
                if (scl_o) begin
                  state <= S_B_LOW;
                  scl_o <= 1'b0;
                end else begin
                  state <= S_B_SET;
                  sda_o <= dat_i[4] ? txr[7] : 1'b1;
                end
              end else begin
                bitcnt <= 4'd9;
                if (scl_o) begin
                  state <= S_B_LOW;
                  scl_o <= 1'b0;
                end else begin
                  state <= S_P_SDA_LOW;
                  sda_o <= 1'b0;
                end
              end
            end
          end
          default: ;
        endcase
      end

      // command state machine
      case (state)
        S_IDLE: ;
        S_ST_SDA_REL: if (tick) begin
          state <= S_ST_SCL_REL;
          scl_o <= 1'b1;
          cnt   <= load;
        end
        S_ST_SCL_REL: if (tick) begin
          state <= S_ST_SDA_LOW;
          sda_o <= 1'b0;
          cnt   <= load;
        end
        S_ST_SDA_LOW: if (tick) begin
          state <= S_ST_SCL_LOW;
          scl_o <= 1'b0;
          cnt   <= load;
        end
        S_ST_SCL_LOW: if (tick) begin
          state <= S_B_SET;
          sda_o <= bitval;
          cnt   <= load;
        end
        S_B_LOW: if (tick) begin
          if (bitcnt == 4'd9) begin
            if (cmd_sto) begin
              state <= S_P_SDA_LOW;
              sda_o <= 1'b0;
              cnt   <= load;
            end else begin
              state <= S_IDLE;
              tip   <= 1'b0;
              ifl   <= 1'b1;
              if (cmd_rd) rxr <= shreg;
            end
          end else begin
            state <= S_B_SET;
            sda_o <= bitval;
            cnt   <= load;
          end
        end
        S_B_SET: if (tick) begin
          state <= S_B_RISE;
          scl_o <= 1'b1;
          cnt   <= load;
        end
        S_B_RISE: if (tick) begin
          state <= S_B_HIGH;
          cnt   <= load;
          if (bitcnt < 4'd8) shreg <= {shreg[6:0], sda_i};
          else if (cmd_wr)   rxack <= sda_i;
        end
        S_B_HIGH: if (tick) begin
          state  <= S_B_LOW;
          scl_o  <= 1'b0;
          bitcnt <= bitcnt + 4'd1;
          cnt    <= load;
        end
        S_P_SDA_LOW: if (tick) begin
          state <= S_P_SCL_HIGH;
          scl_o <= 1'b1;
          cnt   <= load;
        end
        S_P_SCL_HIGH: if (tick) begin
          sda_o <= 1'b1;
          state <= S_IDLE;
          tip   <= 1'b0;
          ifl   <= 1'b1;
          if (cmd_rd) rxr <= shreg;
        end
        default: state <= S_IDLE;
      endcase

      // bus busy tracking
      if (ctr_en) begin
        if (start_cond)     busy <= 1'b1;
        else if (stop_cond) busy <= 1'b0;
      end

      // arbitration lost
      if (al_ev) begin
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        state <= S_IDLE;
        tip   <= 1'b0;
        al    <= 1'b1;
        ifl   <= 1'b1;
      end
    end
  end

endmodule

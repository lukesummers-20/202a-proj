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
    S_IDLE,   // waiting for command
    S_RSDA,   // repeated start: scl low, release sda
    S_RSCLH,  // scl released (wait for stretch), sda released
    S_STAD,   // start condition: sda low while scl high
    S_STAL,   // scl low after start
    S_BLA,    // low phase, sda holds
    S_BLB,    // low phase, sda set to bit value
    S_BHA,    // high phase (wait for stretch)
    S_BHB,    // high phase, sample
    S_PSL,    // stop setup: scl low, sda low
    S_PSH,    // stop: scl high, sda low
    S_PSD     // stop: sda released while scl high
  } state_t;

  state_t state;
  logic [15:0] prer;
  logic [15:0] pc;
  logic en, ien;
  logic [7:0] txr, rxr, txsr, read_mux;
  logic [3:0] bitcnt;
  logic cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic hold, rxack, busy, al, tip, ifl;
  logic scl_q, sda_q;
  logic access, accept, stretch_wait, tick, gen_stop, stop_det, bus_start;
  logic al_data, al_ack, al_stop, al_now, bitval;

  assign access       = cyc_i & stb_i & ~ack_o;
  assign accept       = access & we_i & (adr_i == 3'd4) & en & (state == S_IDLE)
                        & (dat_i[6] | dat_i[5] | dat_i[4]);
  assign stretch_wait = ((state == S_RSCLH) || (state == S_BHA) || (state == S_PSH)) & ~scl_i;
  assign tick         = (pc == prer) & ~stretch_wait;
  assign gen_stop     = (state == S_PSL) || (state == S_PSH) || (state == S_PSD);
  assign stop_det     = scl_i & scl_q & ~sda_q & sda_i;
  assign bus_start    = scl_i & scl_q & sda_q & ~sda_i;
  assign inta_o       = ifl & ien;

  assign al_data = (state == S_BHB) && tick && (bitcnt < 4'd8) && cmd_wr && sda_o && ~sda_i;
  assign al_ack  = (state == S_BHB) && tick && (bitcnt == 4'd8) && cmd_rd && sda_o && ~sda_i;
  assign al_stop = (state != S_IDLE) && ~gen_stop && stop_det;
  assign al_now  = al_data | al_ack | al_stop;

  // value of sda for the slot indicated by bitcnt
  always_comb begin
    if (bitcnt == 4'd8)
      bitval = cmd_rd ? cmd_ack : 1'b1;
    else
      bitval = cmd_wr ? txsr[7] : 1'b1;
  end

  always_comb begin
    case (adr_i)
      3'd0:    read_mux = prer[7:0];
      3'd1:    read_mux = prer[15:8];
      3'd2:    read_mux = {en, ien, 6'b0};
      3'd3:    read_mux = rxr;
      3'd4:    read_mux = {rxack, busy, al, 3'b000, tip, ifl};
      default: read_mux = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state   <= S_IDLE;
      prer    <= 16'hFFFF;
      en      <= 1'b0;
      ien     <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      txsr    <= 8'h00;
      bitcnt  <= 4'd0;
      cmd_sto <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_wr  <= 1'b0;
      cmd_ack <= 1'b0;
      hold    <= 1'b0;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      ifl     <= 1'b0;
      pc      <= 16'd0;
      scl_q   <= 1'b1;
      sda_q   <= 1'b1;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      scl_q <= scl_i;
      sda_q <= sda_i;
      ack_o <= access;

      // bit timer
      if ((state == S_IDLE) || tick || stretch_wait)
        pc <= 16'd0;
      else
        pc <= pc + 16'd1;

      // bus busy tracking
      if (bus_start)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // register access
      if (access) begin
        dat_o <= read_mux;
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
              if (dat_i[0]) ifl <= 1'b0;   // IACK
            end
            default: ;
          endcase
        end
      end

      // command acceptance, abort, and sequencing
      if (accept) begin
        cmd_sto <= dat_i[6];
        cmd_rd  <= dat_i[5];
        cmd_wr  <= dat_i[4];
        cmd_ack <= dat_i[3];
        txsr    <= txr;
        bitcnt  <= 4'd0;
        tip     <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[7]) begin
          if (hold) begin
            state <= S_RSDA;
            sda_o <= 1'b1;
          end else begin
            state <= S_RSCLH;
            scl_o <= 1'b1;
            sda_o <= 1'b1;
          end
        end else if (dat_i[5] | dat_i[4]) begin
          state <= S_BLA;
        end else begin
          state <= S_PSL;
          scl_o <= 1'b0;
          sda_o <= 1'b0;
        end
      end else if (al_now) begin
        state <= S_IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        hold  <= 1'b0;
        al    <= 1'b1;
        ifl   <= 1'b1;
        tip   <= 1'b0;
      end else if (tick && (state != S_IDLE)) begin
        case (state)
          S_RSDA: begin
            state <= S_RSCLH;
            scl_o <= 1'b1;
          end
          S_RSCLH: begin
            state <= S_STAD;
            sda_o <= 1'b0;
          end
          S_STAD: begin
            state <= S_STAL;
            scl_o <= 1'b0;
          end
          S_STAL: begin
            state <= S_BLA;
          end
          S_BLA: begin
            if (bitcnt == 4'd9) begin
              if (cmd_sto) begin
                state <= S_PSL;
                sda_o <= 1'b0;
              end else begin
                state <= S_IDLE;
                hold  <= 1'b1;
                tip   <= 1'b0;
                ifl   <= 1'b1;
              end
            end else begin
              state <= S_BLB;
              sda_o <= bitval;
            end
          end
          S_BLB: begin
            state <= S_BHA;
            scl_o <= 1'b1;
          end
          S_BHA: begin
            state <= S_BHB;
          end
          S_BHB: begin
            if (bitcnt < 4'd8) begin
              if (cmd_rd) rxr  <= {rxr[6:0], sda_i};
              if (cmd_wr) txsr <= {txsr[6:0], 1'b0};
            end else begin
              if (cmd_wr) rxack <= sda_i;
            end
            bitcnt <= bitcnt + 4'd1;
            scl_o  <= 1'b0;
            state  <= S_BLA;
          end
          S_PSL: begin
            state <= S_PSH;
            scl_o <= 1'b1;
          end
          S_PSH: begin
            state <= S_PSD;
            sda_o <= 1'b1;
          end
          S_PSD: begin
            state <= S_IDLE;
            hold  <= 1'b0;
            tip   <= 1'b0;
            ifl   <= 1'b1;
          end
          default: begin
            state <= S_IDLE;
          end
        endcase
      end
    end
  end

endmodule

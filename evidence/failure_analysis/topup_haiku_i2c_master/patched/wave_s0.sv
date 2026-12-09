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
    S_IDLE = 4'd0,
    S_HOLD = 4'd1,
    S_ST0  = 4'd2,
    S_ST1  = 4'd3,
    S_ST2  = 4'd4,
    S_ST3  = 4'd5,
    S_ST4  = 4'd6,
    S_BQ0  = 4'd7,
    S_BQ1  = 4'd8,
    S_BQ2  = 4'd9,
    S_BQ3  = 4'd10,
    S_SP0  = 4'd11,
    S_SP1  = 4'd12,
    S_SP2  = 4'd13,
    S_SP3  = 4'd14
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic [3:0]  bitcnt;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        tip, irq_if, al, busy, rxack;
  logic [15:0] pcnt;
  logic        sda_d, scl_d;

  // combinational helpers
  logic        tick;
  logic        en, ien;
  logic        start;
  logic        in_xfer;
  logic        busy_start, busy_stop;
  logic        exp1, lost_bit, lost_stop, lost;
  logic        data_bit;
  logic [7:0]  sr;
  logic [7:0]  rd_data;

  always_comb begin
    tick       = (pcnt == 16'd0);
    en         = ctr[7];
    ien        = ctr[6];
    start      = cyc_i & stb_i & ~ack_o;
    in_xfer    = (state >= S_ST0) && (state <= S_BQ3);
    busy_start = scl_i & scl_d & sda_d & ~sda_i;
    busy_stop  = scl_i & scl_d & ~sda_d & sda_i;
    exp1       = (cmd_wr && (bitcnt != 4'd8) && shreg[7]) ||
                 (cmd_rd && (bitcnt == 4'd8) && cmd_ack);
    lost_bit   = (state == S_BQ2) && tick && exp1 && ~sda_i;
    lost_stop  = in_xfer && busy_stop;
    lost       = lost_bit | lost_stop;
    sr         = {rxack, busy, al, 3'b000, tip, irq_if};
    case (adr_i)
      3'd0:    rd_data = prer[7:0];
      3'd1:    rd_data = prer[15:8];
      3'd2:    rd_data = ctr;
      3'd3:    rd_data = rxr;
      3'd4:    rd_data = sr;
      default: rd_data = 8'h00;
    endcase
    if (bitcnt == 4'd8)
      data_bit = cmd_rd ? cmd_ack : 1'b1;
    else
      data_bit = cmd_wr ? shreg[7] : 1'b1;
    inta_o = irq_if & ien;
  end

  // output lines, driven from state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_IDLE: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD: begin scl_o = 1'b0; sda_o = 1'b1; end
      S_ST0:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_ST1:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_ST2:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_ST3:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_ST4:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_BQ0:  begin scl_o = 1'b0; sda_o = data_bit; end
      S_BQ1:  begin scl_o = 1'b1; sda_o = data_bit; end
      S_BQ2:  begin scl_o = 1'b1; sda_o = data_bit; end
      S_BQ3:  begin scl_o = 1'b0; sda_o = data_bit; end
      S_SP0:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_SP1:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SP2:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SP3:  begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      ctr     <= 8'h00;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shreg   <= 8'h00;
      bitcnt  <= 4'd0;
      cmd_sta <= 1'b0;
      cmd_sto <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_wr  <= 1'b0;
      cmd_ack <= 1'b0;
      tip     <= 1'b0;
      irq_if  <= 1'b0;
      al      <= 1'b0;
      busy    <= 1'b0;
      rxack   <= 1'b0;
      pcnt    <= 16'd0;
      sda_d   <= 1'b1;
      scl_d   <= 1'b1;
      state   <= S_IDLE;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      // bus edge detection and busy tracking
      sda_d <= sda_i;
      scl_d <= scl_i;
      if (busy_start)
        busy <= 1'b1;
      else if (busy_stop)
        busy <= 1'b0;

      // prescaler: tick every PRER+1 clocks
      if (tick || state == S_IDLE || state == S_HOLD)
        pcnt <= prer;
      else
        pcnt <= pcnt - 16'd1;

      // bus acknowledge: one cycle per access
      ack_o <= start;

      // bit engine / command sequencer
      if (lost) begin
        al    <= 1'b1;
        irq_if <= 1'b1;
        tip   <= 1'b0;
        state <= S_IDLE;
      end else begin
        case (state)
          S_IDLE, S_HOLD: ;
          S_ST0: if (tick) state <= S_ST1;
          S_ST1: if (tick && scl_i) state <= S_ST2;
          S_ST2: if (tick) state <= S_ST3;
          S_ST3: if (tick) state <= S_ST4;
          S_ST4: if (tick) state <= S_BQ0;
          S_BQ0: if (tick) state <= S_BQ1;
          S_BQ1: if (tick && scl_i) state <= S_BQ2;
          S_BQ2: if (tick) begin
            if (cmd_rd && (bitcnt != 4'd8))
              shreg <= {shreg[6:0], sda_i};
            if (cmd_wr && (bitcnt == 4'd8))
              rxack <= sda_i;
            state <= S_BQ3;
          end
          S_BQ3: if (tick) begin
            if (cmd_rd && (bitcnt == 4'd7))
              rxr <= shreg;
            if (cmd_wr)
              shreg <= {shreg[6:0], 1'b0};
            if (bitcnt == 4'd8) begin
              if (cmd_sto) begin
                state <= S_SP0;
              end else begin
                state  <= S_HOLD;
                tip    <= 1'b0;
                irq_if <= 1'b1;
              end
            end else begin
              bitcnt <= bitcnt + 4'd1;
              state  <= S_BQ0;
            end
          end
          S_SP0: if (tick) state <= S_SP1;
          S_SP1: if (tick && scl_i) state <= S_SP2;
          S_SP2: if (tick) state <= S_SP3;
          S_SP3: if (tick) begin
            state  <= S_IDLE;
            tip    <= 1'b0;
            irq_if <= 1'b1;
          end
          default: state <= S_IDLE;
        endcase
      end

      // register access (takes effect once per access)
      if (start) begin
        dat_o <= rd_data;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b000000};
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0])
                irq_if <= 1'b0;
              if (en && (state == S_IDLE || state == S_HOLD) &&
                  (dat_i[4] || dat_i[5] || dat_i[6])) begin
                cmd_sta <= dat_i[7];
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                bitcnt  <= 4'd0;
                tip     <= 1'b1;
                if (dat_i[7])
                  al <= 1'b0;
                shreg <= txr;
                if (dat_i[7])
                  state <= (state == S_HOLD) ? S_ST0 : S_ST1;
                else if (dat_i[4] || dat_i[5])
                  state <= S_BQ0;
                else
                  state <= S_SP0;
              end
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule

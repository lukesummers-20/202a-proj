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
    S_IDLE     = 4'd0,
    S_RSTA_SDA = 4'd1,
    S_STA_HI   = 4'd2,
    S_STA_FALL = 4'd3,
    S_STA_LO   = 4'd4,
    S_DLO      = 4'd5,
    S_DHI      = 4'd6,
    S_FIN      = 4'd7,
    S_SP_LO    = 4'd8,
    S_SP_HI    = 4'd9,
    S_SP_SDA   = 4'd10
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr, txsr, rxr;
  logic [3:0]  bitcnt;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        tip, al, iflag, busy, rxack, holding;
  logic [16:0] cnt;
  logic        scl_d, sda_d;

  logic        acc, cmd_accept, tick, last, scl_hi_state, sp_state;
  logic [16:0] lim;
  logic        dsda, send_one, arb_data, arb_stop, arb, start_det, stop_det;
  logic [7:0]  sr_val;

  assign acc        = cyc_i & stb_i & ~ack_o;
  assign cmd_accept = acc & we_i & (adr_i == 3'd4) & ctr[7] &
                      (dat_i[6] | dat_i[5] | dat_i[4]);
  assign sr_val     = {rxack, busy, al, 3'b000, tip, iflag};
  assign inta_o     = iflag & ctr[6];

  // Combinational helper signals
  always_comb begin
    scl_hi_state = (state == S_STA_HI) || (state == S_STA_FALL) ||
                   (state == S_DHI) || (state == S_SP_HI) || (state == S_SP_SDA);
    sp_state     = (state == S_SP_LO) || (state == S_SP_HI) || (state == S_SP_SDA);
    tick         = scl_hi_state ? scl_i : 1'b1;
    lim          = (state == S_SP_SDA) ? {1'b0, prer} : {prer, 1'b1};
    last         = (cnt == lim);
    dsda         = (bitcnt == 4'd8) ? (cmd_wr | cmd_ack) : (~cmd_wr | txsr[7]);
    send_one     = (bitcnt == 4'd8) ? (cmd_rd & cmd_ack) : (cmd_wr & txsr[7]);
    arb_data     = (state == S_DHI) && scl_i && send_one && ~sda_i;
    start_det    = scl_i & scl_d & ~sda_i & sda_d;
    stop_det     = scl_i & scl_d & sda_i & ~sda_d;
    arb_stop     = tip & stop_det & ~sp_state;
    arb          = arb_data | arb_stop;
  end

  // Output line drive (open-drain style: 0 = pull low, 1 = release)
  always_comb begin
    case (state)
      S_IDLE:     begin scl_o = ~holding; sda_o = 1'b1; end
      S_RSTA_SDA: begin scl_o = 1'b0;     sda_o = 1'b1; end
      S_STA_HI:   begin scl_o = 1'b1;     sda_o = 1'b1; end
      S_STA_FALL: begin scl_o = 1'b1;     sda_o = 1'b0; end
      S_STA_LO:   begin scl_o = 1'b0;     sda_o = 1'b0; end
      S_DLO:      begin scl_o = 1'b0;     sda_o = dsda; end
      S_FIN:      begin scl_o = 1'b0;     sda_o = dsda; end
      S_DHI:      begin scl_o = 1'b1;     sda_o = dsda; end
      S_SP_LO:    begin scl_o = 1'b0;     sda_o = 1'b0; end
      S_SP_HI:    begin scl_o = 1'b1;     sda_o = 1'b0; end
      S_SP_SDA:   begin scl_o = 1'b1;     sda_o = 1'b1; end
      default:    begin scl_o = 1'b1;     sda_o = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      txsr     <= 8'h00;
      rxr      <= 8'h00;
      bitcnt   <= 4'd0;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      iflag    <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      holding  <= 1'b0;
      cnt      <= 17'd0;
      scl_d    <= 1'b1;
      sda_d    <= 1'b1;
      state    <= S_IDLE;
      dat_o    <= 8'h00;
      ack_o    <= 1'b0;
    end else begin
      scl_d <= scl_i;
      sda_d <= sda_i;
      ack_o <= acc;

      // Host register access
      if (acc) begin
        case (adr_i)
          3'd0: if (we_i) prer[7:0]  <= dat_i; else dat_o <= prer[7:0];
          3'd1: if (we_i) prer[15:8] <= dat_i; else dat_o <= prer[15:8];
          3'd2: if (we_i) ctr <= {dat_i[7:6], 6'b0}; else dat_o <= ctr;
          3'd3: if (we_i) txr <= dat_i; else dat_o <= rxr;
          3'd4: begin
                  if (we_i) begin
                    if (dat_i[0]) iflag <= 1'b0;
                  end else begin
                    dat_o <= sr_val;
                  end
                end
          default: dat_o <= 8'h00;
        endcase
      end

      // Bus state tracking
      if (start_det) busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // Bit counter for sequencing
      if (state == S_IDLE || cmd_accept || (tick && last))
        cnt <= 17'd0;
      else if (tick)
        cnt <= cnt + 17'd1;

      // Command acceptance
      if (cmd_accept) begin
        cmd_sta <= dat_i[7];
        cmd_sto <= dat_i[6];
        cmd_rd  <= dat_i[5];
        cmd_wr  <= dat_i[4];
        cmd_ack <= dat_i[3];
        tip     <= 1'b1;
        bitcnt  <= 4'd0;
        txsr    <= txr;
        if (dat_i[7]) begin
          al    <= 1'b0;
          state <= holding ? S_RSTA_SDA : S_STA_HI;
        end else if (dat_i[5] | dat_i[4]) begin
          state <= S_DLO;
        end else begin
          state <= S_SP_LO;
        end
      end else if (state != S_IDLE && tick && last) begin
        case (state)
          S_RSTA_SDA: state <= S_STA_HI;
          S_STA_HI:   state <= S_STA_FALL;
          S_STA_FALL: state <= S_STA_LO;
          S_STA_LO:   state <= (cmd_rd | cmd_wr) ? S_DLO : S_SP_LO;
          S_DLO:      state <= S_DHI;
          S_DHI: begin
            if (bitcnt != 4'd8) begin
              if (cmd_rd) rxr <= {rxr[6:0], sda_i};
              if (cmd_wr) txsr <= {txsr[6:0], 1'b0};
              bitcnt <= bitcnt + 4'd1;
              state  <= S_DLO;
            end else begin
              if (cmd_wr) rxack <= sda_i;
              state <= cmd_sto ? S_SP_LO : S_FIN;
            end
          end
          S_FIN: begin
            state   <= S_IDLE;
            holding <= 1'b1;
            tip     <= 1'b0;
            iflag   <= 1'b1;
          end
          S_SP_LO:  state <= S_SP_HI;
          S_SP_HI:  state <= S_SP_SDA;
          S_SP_SDA: begin
            state   <= S_IDLE;
            holding <= 1'b0;
            tip     <= 1'b0;
            iflag   <= 1'b1;
          end
          default: state <= S_IDLE;
        endcase
      end

      // Arbitration loss: release bus and abandon command
      if (arb) begin
        state   <= S_IDLE;
        holding <= 1'b0;
        tip     <= 1'b0;
        al      <= 1'b1;
        iflag   <= 1'b1;
      end
    end
  end

endmodule

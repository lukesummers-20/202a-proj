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
    S_STA_PRE,
    S_STA_HI,
    S_STA_SDA,
    S_STA_LO,
    S_BIT_L0,
    S_BIT_H1,
    S_BIT_H2,
    S_BIT_L3,
    S_STO_L0,
    S_STO_HI,
    S_STO_SDA
  } state_t;

  typedef struct packed {
    logic sta;
    logic sto;
    logic rd;
    logic wr;
    logic ack;
  } cmd_t;

  state_t      state;
  state_t      first_st;
  cmd_t        cmd;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  rsh;
  logic [7:0]  txsh;
  logic [3:0]  bcnt;
  logic [15:0] cnt;
  logic        iflag;
  logic        al;
  logic        busy;
  logic        rxack;
  logic        held;
  logic        prev_sda;
  logic        inta_q;

  logic        acc;
  logic        cmd_go;
  logic        tip;
  logic        wait_hi;
  logic        cnt_en;
  logic        adv;
  logic        start_det;
  logic        stop_det;
  logic        sto_state;
  logic        cur_bit;
  logic        check;
  logic        al_ev;
  logic [7:0]  rmux;
  logic        scl_n;
  logic        sda_n;

  always_comb begin
    acc       = cyc_i & stb_i & ~ack_o;
    cmd_go    = acc & we_i & (adr_i == 3'd4) & ctr[7] & (state == S_IDLE) &
                (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]);
    tip       = (state != S_IDLE);
    wait_hi   = (state == S_STA_HI) || (state == S_STA_SDA) || (state == S_BIT_H1) ||
                (state == S_BIT_H2) || (state == S_STO_HI) || (state == S_STO_SDA);
    cnt_en    = tip & (~wait_hi | scl_i);
    adv       = tip & (cnt == prer) & (~wait_hi | scl_i);
    start_det = scl_i & prev_sda & ~sda_i;
    stop_det  = scl_i & ~prev_sda & sda_i;
    sto_state = (state == S_STO_L0) || (state == S_STO_HI) || (state == S_STO_SDA);

    if (cmd.wr)
      cur_bit = (bcnt == 4'd8) ? 1'b1 : txsh[7];
    else
      cur_bit = (bcnt == 4'd8) ? cmd.ack : 1'b1;

    check  = cur_bit & ((cmd.wr & (bcnt != 4'd8)) | (cmd.rd & (bcnt == 4'd8)));
    al_ev  = tip & ((stop_det & ~sto_state) |
                    (adv & (state == S_BIT_H2) & check & ~sda_i));

    if (dat_i[7])
      first_st = held ? S_STA_PRE : S_STA_HI;
    else if (dat_i[4] | dat_i[5])
      first_st = S_BIT_L0;
    else
      first_st = S_STO_L0;

    unique case (adr_i)
      3'd0:    rmux = prer[7:0];
      3'd1:    rmux = prer[15:8];
      3'd2:    rmux = ctr;
      3'd3:    rmux = rxr;
      3'd4:    rmux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rmux = 8'h00;
    endcase
  end

  always_comb begin
    scl_n = 1'b1;
    sda_n = 1'b1;
    unique case (state)
      S_IDLE:    begin scl_n = ~held; sda_n = 1'b1; end
      S_STA_PRE: begin scl_n = 1'b0;  sda_n = 1'b1; end
      S_STA_HI:  begin scl_n = 1'b1;  sda_n = 1'b1; end
      S_STA_SDA: begin scl_n = 1'b1;  sda_n = 1'b0; end
      S_STA_LO:  begin scl_n = 1'b0;  sda_n = 1'b0; end
      S_BIT_L0,
      S_BIT_L3:  begin scl_n = 1'b0;  sda_n = cur_bit; end
      S_BIT_H1,
      S_BIT_H2:  begin scl_n = 1'b1;  sda_n = cur_bit; end
      S_STO_L0:  begin scl_n = 1'b0;  sda_n = 1'b0; end
      S_STO_HI:  begin scl_n = 1'b1;  sda_n = 1'b0; end
      S_STO_SDA: begin scl_n = 1'b1;  sda_n = 1'b1; end
      default:   begin scl_n = 1'b1;  sda_n = 1'b1; end
    endcase
  end

  assign scl_o = scl_n;
  assign sda_o = sda_n;

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      cmd      <= '0;
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rsh      <= 8'h00;
      txsh     <= 8'h00;
      bcnt     <= 4'd0;
      cnt      <= 16'd0;
      iflag    <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      held     <= 1'b0;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      inta_o   <= 1'b0;
      inta_q   <= 1'b0;
    end else begin
      prev_sda <= sda_i;
      ack_o    <= acc;
      inta_o   <= iflag & ctr[6];

      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      if (acc && !we_i)
        dat_o <= rmux;

      if (acc && we_i) begin
        unique case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          3'd4: if (dat_i[0]) iflag <= 1'b0;
          default: ;
        endcase
      end

      if (al_ev) begin
        state <= S_IDLE;
        held  <= 1'b0;
        al    <= 1'b1;
        iflag <= 1'b1;
        cnt   <= 16'd0;
      end else if (cmd_go) begin
        cmd.sta <= dat_i[7];
        cmd.sto <= dat_i[6];
        cmd.rd  <= dat_i[5];
        cmd.wr  <= dat_i[4];
        cmd.ack <= dat_i[3];
        if (dat_i[7])
          al <= 1'b0;
        txsh  <= txr;
        bcnt  <= 4'd0;
        cnt   <= 16'd0;
        state <= first_st;
      end else if (tip) begin
        if (adv) begin
          cnt <= 16'd0;
          unique case (state)
            S_STA_PRE: state <= S_STA_HI;
            S_STA_HI:  state <= S_STA_SDA;
            S_STA_SDA: state <= S_STA_LO;
            S_STA_LO: begin
              if (cmd.wr | cmd.rd) begin
                state <= S_BIT_L0;
                bcnt  <= 4'd0;
              end else if (cmd.sto) begin
                state <= S_STO_L0;
              end else begin
                state <= S_IDLE;
                iflag <= 1'b1;
                held  <= 1'b1;
              end
            end
            S_BIT_L0: state <= S_BIT_H1;
            S_BIT_H1: state <= S_BIT_H2;
            S_BIT_H2: begin
              state <= S_BIT_L3;
              if (cmd.rd & (bcnt != 4'd8))
                rsh <= {rsh[6:0], sda_i};
              if (cmd.wr & (bcnt == 4'd8))
                rxack <= sda_i;
            end
            S_BIT_L3: begin
              if (bcnt == 4'd8) begin
                if (cmd.rd)
                  rxr <= rsh;
                if (cmd.sto) begin
                  state <= S_STO_L0;
                end else begin
                  state <= S_IDLE;
                  iflag <= 1'b1;
                  held  <= 1'b1;
                end
              end else begin
                bcnt  <= bcnt + 4'd1;
                state <= S_BIT_L0;
                if (cmd.wr)
                  txsh <= {txsh[6:0], 1'b0};
              end
            end
            S_STO_L0: state <= S_STO_HI;
            S_STO_HI: state <= S_STO_SDA;
            S_STO_SDA: begin
              state <= S_IDLE;
              iflag <= 1'b1;
              held  <= 1'b0;
            end
            default: state <= S_IDLE;
          endcase
        end else if (cnt_en) begin
          cnt <= cnt + 16'd1;
        end
      end
    end
  end

endmodule

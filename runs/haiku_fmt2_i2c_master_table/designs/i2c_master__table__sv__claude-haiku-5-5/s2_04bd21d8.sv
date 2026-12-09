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

  // Each state lasts one quarter of a bit cycle (P = PRER+1 clk cycles)
  typedef enum logic [3:0] {
    S_IDLE = 4'd0,
    S_STA0 = 4'd1,
    S_STA1 = 4'd2,
    S_STA2 = 4'd3,
    S_STA3 = 4'd4,
    S_BIT0 = 4'd5,
    S_BIT1 = 4'd6,
    S_BIT2 = 4'd7,
    S_BIT3 = 4'd8,
    S_STO0 = 4'd9,
    S_STO1 = 4'd10,
    S_STO2 = 4'd11
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        iflag;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic [3:0]  bcnt;
  logic [15:0] cnt;
  logic        bus_own;
  logic        scl_low_hold;
  logic        prev_scl, prev_sda;

  logic        ien;
  logic        acc;
  logic        wr_cr;
  logic        cmd_go;
  logic        seg_done;
  logic        hold_cnt;
  logic        bit_v;
  logic        bus_start, bus_stop, stop_al, al_hit, abort;
  logic [7:0]  rmux;

  // ---------------- combinational helpers ----------------
  always_comb begin
    ien = ctr[6];
    acc = cyc_i & stb_i & ~ack_o;
    wr_cr = acc & we_i & (adr_i == 3'd4);
    cmd_go = wr_cr & ctr[7] & (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]) & (state == S_IDLE);
  end

  always_comb begin
    case (adr_i)
      3'd0:    rmux = prer[7:0];
      3'd1:    rmux = prer[15:8];
      3'd2:    rmux = ctr;
      3'd3:    rmux = rxr;
      3'd4:    rmux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rmux = 8'h00;
    endcase
  end

  // Data bit value driven during bit states
  always_comb begin
    if (bcnt == 4'd8)
      bit_v = cmd_rd ? cmd_ack : 1'b1;
    else if (cmd_wr)
      bit_v = txr[~bcnt[2:0]];
    else
      bit_v = 1'b1;
  end

  // Line outputs as a function of the state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_IDLE: begin scl_o = ~scl_low_hold; sda_o = 1'b1; end
      S_STA0: begin scl_o = 1'b0; sda_o = 1'b1; end
      S_STA1: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_STA2: begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STA3: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_BIT0: begin scl_o = 1'b0; sda_o = bit_v; end
      S_BIT1: begin scl_o = 1'b1; sda_o = bit_v; end
      S_BIT2: begin scl_o = 1'b1; sda_o = bit_v; end
      S_BIT3: begin scl_o = 1'b0; sda_o = bit_v; end
      S_STO0: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STO1: begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STO2: begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  // Phase timing: a segment ends after P cycles; high segments wait for scl_i
  always_comb begin
    hold_cnt = scl_o & ~scl_i;
    seg_done = (cnt == prer) & (~scl_o | scl_i);
  end

  // Bus monitor
  always_comb begin
    bus_start = prev_sda & ~sda_i & scl_i & prev_scl;
    bus_stop  = ~prev_sda & sda_i & scl_i & prev_scl;
    stop_al   = bus_stop & (state != S_IDLE) & (state != S_STO0) &
                (state != S_STO1) & (state != S_STO2);
    al_hit    = (state == S_BIT2) & seg_done &
                ( (cmd_wr & (bcnt != 4'd8) & txr[~bcnt[2:0]] & ~sda_i) |
                  (cmd_rd & (bcnt == 4'd8) & cmd_ack & ~sda_i) );
    abort     = (state != S_IDLE) & (al_hit | stop_al);
  end

  assign inta_o = iflag & ien;

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      state        <= S_IDLE;
      prer         <= 16'hFFFF;
      ctr          <= 8'h00;
      txr          <= 8'h00;
      rxr          <= 8'h00;
      rxack        <= 1'b0;
      busy         <= 1'b0;
      al           <= 1'b0;
      tip          <= 1'b0;
      iflag        <= 1'b0;
      cmd_sta      <= 1'b0;
      cmd_sto      <= 1'b0;
      cmd_rd       <= 1'b0;
      cmd_wr       <= 1'b0;
      cmd_ack      <= 1'b0;
      bcnt         <= 4'd0;
      cnt          <= 16'd0;
      bus_own      <= 1'b0;
      scl_low_hold <= 1'b0;
      prev_scl     <= 1'b1;
      prev_sda     <= 1'b1;
      ack_o        <= 1'b0;
      dat_o        <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= acc;
      if (acc) dat_o <= rmux;

      // Register writes from the host bus
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          3'd4: begin
            if (dat_i[7]) al <= 1'b0;
            if (dat_i[0]) iflag <= 1'b0;
          end
          default: ;
        endcase
      end

      // BUSY follows the bus
      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      // Segment timer
      if ((state == S_IDLE) || seg_done || hold_cnt) cnt <= 16'd0;
      else                                           cnt <= cnt + 16'd1;

      // Command engine
      if (abort) begin
        state        <= S_IDLE;
        al           <= 1'b1;
        iflag        <= 1'b1;
        tip          <= 1'b0;
        bus_own      <= 1'b0;
        scl_low_hold <= 1'b0;
      end else if (cmd_go) begin
        cmd_sta <= dat_i[7];
        cmd_sto <= dat_i[6];
        cmd_rd  <= dat_i[5];
        cmd_wr  <= dat_i[4];
        cmd_ack <= dat_i[3];
        tip     <= dat_i[5] | dat_i[4];
        bcnt    <= 4'd0;
        if (dat_i[7])                 state <= bus_own ? S_STA0 : S_STA1;
        else if (dat_i[5] | dat_i[4]) state <= S_BIT0;
        else                          state <= S_STO0;
      end else if ((state != S_IDLE) && seg_done) begin
        case (state)
          S_STA0: state <= S_STA1;
          S_STA1: state <= S_STA2;
          S_STA2: state <= S_STA3;
          S_STA3: begin
            bus_own <= 1'b1;
            if (cmd_rd | cmd_wr) begin
              state <= S_BIT0;
              bcnt  <= 4'd0;
            end else if (cmd_sto) begin
              state <= S_STO0;
            end else begin
              state        <= S_IDLE;
              iflag        <= 1'b1;
              tip          <= 1'b0;
              scl_low_hold <= 1'b1;
            end
          end
          S_BIT0: state <= S_BIT1;
          S_BIT1: state <= S_BIT2;
          S_BIT2: begin
            if (cmd_rd && (bcnt != 4'd8)) rxr <= {rxr[6:0], sda_i};
            if (cmd_wr && (bcnt == 4'd8)) rxack <= sda_i;
            state <= S_BIT3;
          end
          S_BIT3: begin
            if (bcnt == 4'd8) begin
              if (cmd_sto) begin
                state <= S_STO0;
              end else begin
                state        <= S_IDLE;
                iflag        <= 1'b1;
                tip          <= 1'b0;
                scl_low_hold <= 1'b1;
              end
            end else begin
              bcnt  <= bcnt + 4'd1;
              state <= S_BIT0;
            end
          end
          S_STO0: state <= S_STO1;
          S_STO1: state <= S_STO2;
          S_STO2: begin
            state        <= S_IDLE;
            bus_own      <= 1'b0;
            scl_low_hold <= 1'b0;
            tip          <= 1'b0;
            iflag        <= 1'b1;
          end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule

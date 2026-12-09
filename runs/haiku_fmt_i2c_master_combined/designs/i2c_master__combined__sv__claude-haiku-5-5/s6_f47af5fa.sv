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
    S_WAIT = 4'd1,
    S_RS0  = 4'd2,
    S_RS1  = 4'd3,
    S_SA   = 4'd4,
    S_SB   = 4'd5,
    S_B0   = 4'd6,
    S_B1   = 4'd7,
    S_B2   = 4'd8,
    S_B3   = 4'd9,
    S_SP0  = 4'd10,
    S_SP1  = 4'd11,
    S_SP2  = 4'd12
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  sh;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        iflag;
  logic        held;
  logic        prev_sda;
  logic        c_sta;
  logic        c_sto;
  logic        c_rd;
  logic        c_wr;
  logic        c_ack;
  logic [3:0]  bc;
  logic [15:0] cnt;

  logic scl_v;
  logic sda_v;
  logic dv;
  logic tick;
  logic pend;
  logic acc;
  logic cmd_go;
  logic wr_cr;
  logic al_chk;
  logic al_ev;
  logic stop_ev;
  logic en;
  logic ien;

  assign acc     = cyc_i & stb_i & ~ack_o;
  assign en      = ctr[7];
  assign ien     = ctr[6];
  assign wr_cr   = acc & we_i & (adr_i == 3'd4);
  assign cmd_go  = wr_cr & en & (dat_i[6] | dat_i[5] | dat_i[4]);

  // high phases count only when the clock line is actually high (clock stretching)
  assign tick    = ~scl_v | scl_i;
  assign pend    = tick & (cnt == prer);

  // data value driven in the current bit slot
  always_comb begin
    if (c_rd)
      dv = (bc == 4'd8) ? c_ack : 1'b1;
    else
      dv = (bc == 4'd8) ? 1'b1 : sh[7];
  end

  // per-state line levels
  always_comb begin
    case (state)
      S_IDLE:  begin scl_v = 1'b1; sda_v = 1'b1; end
      S_WAIT:  begin scl_v = 1'b0; sda_v = 1'b1; end
      S_RS0:   begin scl_v = 1'b0; sda_v = 1'b1; end
      S_RS1:   begin scl_v = 1'b1; sda_v = 1'b1; end
      S_SA:    begin scl_v = 1'b1; sda_v = 1'b0; end
      S_SB:    begin scl_v = 1'b0; sda_v = 1'b0; end
      S_B0:    begin scl_v = 1'b0; sda_v = dv;   end
      S_B1:    begin scl_v = 1'b1; sda_v = dv;   end
      S_B2:    begin scl_v = 1'b1; sda_v = dv;   end
      S_B3:    begin scl_v = 1'b0; sda_v = dv;   end
      S_SP0:   begin scl_v = 1'b0; sda_v = 1'b0; end
      S_SP1:   begin scl_v = 1'b1; sda_v = 1'b0; end
      S_SP2:   begin scl_v = 1'b1; sda_v = 1'b1; end
      default: begin scl_v = 1'b1; sda_v = 1'b1; end
    endcase
  end

  // arbitration loss detection
  assign al_chk  = (c_wr & (bc != 4'd8) & sh[7]) | (c_rd & (bc == 4'd8) & c_ack);
  assign al_ev   = (state == S_B2) & pend & al_chk & ~sda_i;
  assign stop_ev = scl_i & ~prev_sda & sda_i &
                   ~((state == S_IDLE) | (state == S_WAIT) |
                     (state == S_SP0) | (state == S_SP1) | (state == S_SP2));

  assign scl_o  = scl_v;
  assign sda_o  = sda_v;
  assign inta_o = iflag & ien;

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      held     <= 1'b0;
      prev_sda <= 1'b1;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      bc       <= 4'd0;
      cnt      <= 16'd0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      prev_sda <= sda_i;
      ack_o    <= acc;

      // register bus access
      if (acc) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= ctr;
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
          default: dat_o <= 8'h00;
        endcase
        if (we_i) begin
          case (adr_i)
            3'd0:    prer[7:0]  <= dat_i;
            3'd1:    prer[15:8] <= dat_i;
            3'd2:    ctr        <= {dat_i[7:6], 6'b000000};
            3'd3:    txr        <= dat_i;
            default: ;
          endcase
        end
      end

      // bus status tracking (START / STOP seen on the bus)
      if (scl_i & prev_sda & ~sda_i)
        busy <= 1'b1;
      else if (scl_i & ~prev_sda & sda_i)
        busy <= 1'b0;

      // interrupt flag clear
      if (wr_cr && dat_i[0])
        iflag <= 1'b0;

      if (cmd_go) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        bc    <= 4'd0;
        cnt   <= 16'd0;
        sh    <= txr;
        if (dat_i[7])
          al <= 1'b0;
        if (dat_i[5] | dat_i[4])
          tip <= 1'b1;
        if (dat_i[7] && (dat_i[5] | dat_i[4]))
          state <= held ? S_RS0 : S_RS1;
        else if (dat_i[5] | dat_i[4])
          state <= S_B0;
        else
          state <= S_SP0;
      end else if ((state != S_IDLE) && (state != S_WAIT)) begin
        if (al_ev || stop_ev) begin
          state <= S_IDLE;
          al    <= 1'b1;
          iflag <= 1'b1;
          tip   <= 1'b0;
          held  <= 1'b0;
        end else if (tick) begin
          if (pend) begin
            cnt <= 16'd0;
            case (state)
              S_RS0: state <= S_RS1;
              S_RS1: state <= S_SA;
              S_SA:  state <= S_SB;
              S_SB: begin
                state <= S_B0;
                held  <= 1'b1;
                bc    <= 4'd0;
              end
              S_B0: state <= S_B1;
              S_B1: state <= S_B2;
              S_B2: begin
                state <= S_B3;
                if (c_wr && (bc == 4'd8))
                  rxack <= sda_i;
                if (c_rd && (bc != 4'd8))
                  sh <= {sh[6:0], sda_i};
              end
              S_B3: begin
                if (bc != 4'd8) begin
                  bc <= bc + 4'd1;
                  if (c_wr)
                    sh <= {sh[6:0], 1'b0};
                  state <= S_B0;
                end else begin
                  if (c_rd)
                    rxr <= sh;
                  if (c_sto) begin
                    state <= S_SP0;
                  end else begin
                    state <= S_WAIT;
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                  end
                end
              end
              S_SP0: state <= S_SP1;
              S_SP1: state <= S_SP2;
              S_SP2: begin
                state <= S_IDLE;
                tip   <= 1'b0;
                iflag <= 1'b1;
                held  <= 1'b0;
              end
              default: ;
            endcase
          end else begin
            cnt <= cnt + 16'd1;
          end
        end
      end
    end
  end

endmodule

module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);

  typedef enum logic [1:0] {S_IDLE = 2'd0, S_XFER = 2'd1, S_TAIL = 2'd2} state_t;

  logic [7:0]  spcr_q, sper_q;
  logic        spif_q, wcol_q;
  logic [1:0]  tcnt_q;
  logic        ack_q, inta_q, sck_q, mosi_q;
  logic [7:0]  dat_q;
  state_t      state_q;
  logic [3:0]  hcnt_q;
  logic [11:0] div_q;
  logic [7:0]  tx_q, rx_q;
  logic [7:0]  wmem_q [0:3];
  logic [7:0]  rmem_q [0:3];
  logic [1:0]  wrp_q, wrd_q, rrp_q, rrd_q;
  logic [2:0]  wcnt_q, rcnt_q;

  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic        acc, wfull, wempty, rfull, rempty;
  logic [11:0] hm1;
  logic        div_hit, start, complete, wpush, rpop, rpush;
  logic [7:0]  whead, rhead, rx_next, spsr_val;

  assign spe    = spcr_q[6];
  assign cpol   = spcr_q[3];
  assign cpha   = spcr_q[2];
  assign rate   = {sper_q[1:0], spcr_q[1:0]};
  assign acc    = cyc_i & stb_i & ~ack_q;
  assign wfull  = (wcnt_q == 3'd4);
  assign wempty = (wcnt_q == 3'd0);
  assign rfull  = (rcnt_q == 3'd4);
  assign rempty = (rcnt_q == 3'd0);
  assign whead  = wmem_q[wrd_q];
  assign rhead  = rmem_q[rrd_q];
  assign rx_next = {rx_q[6:0], miso_i};
  assign div_hit = (div_q == hm1);
  assign start    = (state_q == S_IDLE) && spe && !wempty;
  assign complete = (state_q == S_XFER) && div_hit && (hcnt_q == 4'd15);
  assign wpush  = acc && we_i && (adr_i == 2'd2) && spe && !wfull;
  assign rpop   = acc && !we_i && (adr_i == 2'd2) && !rempty;
  assign rpush  = complete && !rfull;
  assign spsr_val = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};

  assign dat_o  = dat_q;
  assign ack_o  = ack_q;
  assign inta_o = inta_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  // half-period count minus one, from rate code
  always_comb begin
    case (rate)
      4'b0000: hm1 = 12'd0;
      4'b0001: hm1 = 12'd1;
      4'b0010: hm1 = 12'd3;
      4'b0011: hm1 = 12'd15;
      4'b0100: hm1 = 12'd31;
      4'b0101: hm1 = 12'd7;
      4'b0110: hm1 = 12'd63;
      4'b0111: hm1 = 12'd127;
      4'b1000: hm1 = 12'd255;
      4'b1001: hm1 = 12'd511;
      4'b1010: hm1 = 12'd1023;
      4'b1011: hm1 = 12'd2047;
      default: hm1 = 12'd0;
    endcase
  end

  // FIFO memories (no reset needed)
  always_ff @(posedge clk_i) begin
    if (wpush) wmem_q[wrp_q] <= dat_i;
  end

  always_ff @(posedge clk_i) begin
    if (rpush) rmem_q[rrp_q] <= rx_next;
  end

  // Main sequential logic
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= 8'h10;
      sper_q <= 8'h00;
      spif_q <= 1'b0;
      wcol_q <= 1'b0;
      tcnt_q <= 2'd0;
      ack_q  <= 1'b0;
      inta_q <= 1'b0;
      sck_q  <= 1'b0;
      mosi_q <= 1'b0;
      dat_q  <= 8'h00;
      state_q <= S_IDLE;
      hcnt_q <= 4'd0;
      div_q  <= 12'd0;
      tx_q   <= 8'h00;
      rx_q   <= 8'h00;
      wrp_q  <= 2'd0;
      wrd_q  <= 2'd0;
      wcnt_q <= 3'd0;
      rrp_q  <= 2'd0;
      rrd_q  <= 2'd0;
      rcnt_q <= 3'd0;
    end else begin
      ack_q  <= acc;
      inta_q <= spif_q & spcr_q[7];

      // Bus register access
      if (acc) begin
        dat_q <= 8'h00;
        case (adr_i)
          2'd0: begin
            dat_q <= spcr_q;
            if (we_i) spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          end
          2'd1: dat_q <= spsr_val;
          2'd2: if (!we_i) dat_q <= rhead;
          2'd3: begin
            dat_q <= sper_q;
            if (we_i) sper_q <= dat_i;
          end
          default: dat_q <= 8'h00;
        endcase
      end

      // Transfer engine
      if (!spe) begin
        state_q <= S_IDLE;
        sck_q   <= 1'b0;
        div_q   <= 12'd0;
        hcnt_q  <= 4'd0;
      end else begin
        case (state_q)
          S_IDLE: begin
            sck_q <= cpol;
            div_q <= 12'd0;
            hcnt_q <= 4'd0;
            if (start) begin
              state_q <= S_XFER;
              tx_q    <= whead;
              mosi_q  <= whead[7];
            end
          end
          S_XFER: begin
            if (div_hit) begin
              div_q  <= 12'd0;
              sck_q  <= ~sck_q;
              hcnt_q <= hcnt_q + 4'd1;
              if (!hcnt_q[0]) begin
                // leading edge
                if (cpha) mosi_q <= tx_q[3'd7 - hcnt_q[3:1]];
              end else begin
                // trailing edge: sample miso
                rx_q <= rx_next;
                if (!cpha && (hcnt_q[3:1] != 3'd7))
                  mosi_q <= tx_q[3'd6 - hcnt_q[3:1]];
                if (hcnt_q == 4'd15) state_q <= S_TAIL;
              end
            end else begin
              div_q <= div_q + 12'd1;
            end
          end
          S_TAIL: begin
            if (div_hit) begin
              state_q <= S_IDLE;
              div_q   <= 12'd0;
            end else begin
              div_q <= div_q + 12'd1;
            end
          end
          default: state_q <= S_IDLE;
        endcase
      end

      // FIFO pointers and counts
      if (wpush) wrp_q <= wrp_q + 2'd1;
      if (start) wrd_q <= wrd_q + 2'd1;
      wcnt_q <= wcnt_q + {2'b00, wpush} - {2'b00, start};

      if (rpush) rrp_q <= rrp_q + 2'd1;
      if (rpop)  rrd_q <= rrd_q + 2'd1;
      rcnt_q <= rcnt_q + {2'b00, rpush} - {2'b00, rpop};

      // Flags
      if (acc && we_i && (adr_i == 2'd1)) begin
        if (dat_i[7]) spif_q <= 1'b0;
        if (dat_i[6]) wcol_q <= 1'b0;
      end
      if (acc && we_i && (adr_i == 2'd2) && spe && wfull)
        wcol_q <= 1'b1;
      if (complete) begin
        if (tcnt_q == sper_q[7:6]) begin
          tcnt_q <= 2'd0;
          spif_q <= 1'b1;
        end else begin
          tcnt_q <= tcnt_q + 2'd1;
        end
      end

      // Disabled state: clear FIFOs and flags (highest priority)
      if (!spe) begin
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        tcnt_q <= 2'd0;
        wrp_q  <= 2'd0;
        wrd_q  <= 2'd0;
        wcnt_q <= 3'd0;
        rrp_q  <= 2'd0;
        rrd_q  <= 2'd0;
        rcnt_q <= 3'd0;
      end
    end
  end

endmodule

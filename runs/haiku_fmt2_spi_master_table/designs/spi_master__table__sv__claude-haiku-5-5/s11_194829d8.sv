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

  typedef enum logic {ST_IDLE, ST_XFER} state_t;

  // Registers
  logic [7:0]  spcr_q, sper_q;
  logic        spif_q, wcol_q;
  logic [1:0]  icnt_q;
  logic [7:0]  wmem [4];
  logic [7:0]  rmem [4];
  logic [1:0]  wrp, wwp, rrp, rwp;
  logic [2:0]  wcnt, rcnt;
  state_t      st;
  logic [3:0]  e;
  logic [11:0] cnt;
  logic        sck_q, mosi_q;
  logic [7:0]  txsh, rxsh;
  logic        ack_q;
  logic [7:0]  dat_q;

  // Combinational helpers
  logic        access, wr_spdr, rd_spdr, spe_n;
  logic        wfull, wempty, rfull, rempty;
  logic        start, push_w, pop_r, tick, rf_push;
  logic        cpol, cpha;
  logic [11:0] hm1;
  logic [7:0]  rdmux;
  logic [7:0]  rx_next;
  logic [7:0]  wbyte;

  assign access  = cyc_i & stb_i & ~ack_q;
  assign wr_spdr = access & we_i  & (adr_i == 2'd2);
  assign rd_spdr = access & ~we_i & (adr_i == 2'd2);

  assign cpol = spcr_q[3];
  assign cpha = spcr_q[2];

  assign wfull  = (wcnt == 3'd4);
  assign wempty = (wcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);

  assign wbyte   = wmem[wrp];
  assign start   = (st == ST_IDLE) && !wempty;
  assign push_w  = wr_spdr && !wfull;
  assign pop_r   = rd_spdr && !rempty;
  assign tick    = (st == ST_XFER) && (cnt == hm1);
  assign rf_push = tick && (e == 4'd15);
  assign rx_next = {rxsh[6:0], miso_i};

  // Enable taking effect this cycle (SPCR write may change SPE)
  always_comb begin
    spe_n = spcr_q[6];
    if (access && we_i && (adr_i == 2'd0))
      spe_n = dat_i[6];
  end

  // Half-period count minus one, from rate code {ESPR, SPR}
  always_comb begin
    case ({sper_q[1:0], spcr_q[1:0]})
      4'd0:    hm1 = 12'd0;
      4'd1:    hm1 = 12'd1;
      4'd2:    hm1 = 12'd3;
      4'd3:    hm1 = 12'd15;
      4'd4:    hm1 = 12'd31;
      4'd5:    hm1 = 12'd7;
      4'd6:    hm1 = 12'd63;
      4'd7:    hm1 = 12'd127;
      4'd8:    hm1 = 12'd255;
      4'd9:    hm1 = 12'd511;
      4'd10:   hm1 = 12'd1023;
      4'd11:   hm1 = 12'd2047;
      default: hm1 = 12'd0;
    endcase
  end

  // Read data multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rdmux = spcr_q;
      2'd1:    rdmux = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rdmux = rmem[rrp];
      2'd3:    rdmux = sper_q;
      default: rdmux = 8'h00;
    endcase
  end

  // Outputs
  assign dat_o  = dat_q;
  assign ack_o  = ack_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  always_comb begin
    inta_o = spif_q & spcr_q[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= 8'h10;
      sper_q <= 8'h00;
      spif_q <= 1'b0;
      wcol_q <= 1'b0;
      icnt_q <= 2'd0;
      wrp    <= 2'd0;
      wwp    <= 2'd0;
      rrp    <= 2'd0;
      rwp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      st     <= ST_IDLE;
      e      <= 4'd0;
      cnt    <= 12'd0;
      sck_q  <= 1'b0;
      mosi_q <= 1'b0;
      txsh   <= 8'd0;
      rxsh   <= 8'd0;
      ack_q  <= 1'b0;
      dat_q  <= 8'd0;
    end else begin
      ack_q <= access;
      if (access && !we_i)
        dat_q <= rdmux;

      // Bus register writes (SPSR flag clears, SPCR, SPER)
      if (access && we_i) begin
        case (adr_i)
          2'd0: spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif_q <= 1'b0;
            if (dat_i[6]) wcol_q <= 1'b0;
          end
          2'd3: sper_q <= dat_i;
          default: ;
        endcase
      end

      if (!spe_n) begin
        // Core disabled: clear FIFOs, flags, counters, abandon transfer
        wcnt   <= 3'd0;
        wrp    <= 2'd0;
        wwp    <= 2'd0;
        rcnt   <= 3'd0;
        rrp    <= 2'd0;
        rwp    <= 2'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        icnt_q <= 2'd0;
        st     <= ST_IDLE;
        e      <= 4'd0;
        cnt    <= 12'd0;
        sck_q  <= 1'b0;
      end else begin
        // Write FIFO
        if (wr_spdr) begin
          if (wfull)
            wcol_q <= 1'b1;
          else begin
            wmem[wwp] <= dat_i;
            wwp <= wwp + 2'd1;
          end
        end
        if (start)
          wrp <= wrp + 2'd1;
        wcnt <= wcnt + {2'b0, push_w} - {2'b0, start};

        // Read FIFO
        if (rf_push) begin
          rmem[rwp] <= rx_next;
          rwp <= rwp + 2'd1;
        end
        if (pop_r)
          rrp <= rrp + 2'd1;
        rcnt <= rcnt + {2'b0, rf_push} - {2'b0, pop_r};

        // Transfer engine
        case (st)
          ST_IDLE: begin
            sck_q <= cpol;
            cnt   <= 12'd0;
            e     <= 4'd0;
            if (start) begin
              st   <= ST_XFER;
              if (cpha) begin
                txsh <= wbyte;
              end else begin
                txsh   <= {wbyte[6:0], 1'b0};
                mosi_q <= wbyte[7];
              end
            end
          end

          ST_XFER: begin
            if (cnt == hm1) begin
              cnt   <= 12'd0;
              sck_q <= ~sck_q;
              e     <= e + 4'd1;
              if (!e[0]) begin
                // Leading edge
                if (cpha) begin
                  mosi_q <= txsh[7];
                  txsh   <= {txsh[6:0], 1'b0};
                end
              end else begin
                // Trailing edge: sample miso
                rxsh <= rx_next;
                if (!cpha && (e != 4'd15)) begin
                  mosi_q <= txsh[7];
                  txsh   <= {txsh[6:0], 1'b0};
                end
                if (e == 4'd15) begin
                  st <= ST_IDLE;
                  // Block counter for SPIF (set takes priority over earlier clear)
                  if (icnt_q == sper_q[7:6]) begin
                    spif_q <= 1'b1;
                    icnt_q <= 2'd0;
                  end else begin
                    icnt_q <= icnt_q + 2'd1;
                  end
                end
              end
            end else begin
              cnt <= cnt + 12'd1;
            end
          end

          default: st <= ST_IDLE;
        endcase
      end
    end
  end

endmodule

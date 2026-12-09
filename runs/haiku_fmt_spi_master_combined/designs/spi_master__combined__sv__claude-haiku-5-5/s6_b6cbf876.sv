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

  // ------------------------------------------------------------------
  // State
  // ------------------------------------------------------------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic        busy;
  logic        sck_q, mosi_q;
  logic [4:0]  ecnt;          // edges done in current byte (16 = gap)
  logic [11:0] hcnt;          // half-period counter
  logic [7:0]  txsh, rxsh;
  logic [1:0]  bcnt;          // transfers in current SPIF block

  logic [7:0]  wmem [4];
  logic [7:0]  rmem [4];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;

  // ------------------------------------------------------------------
  // Combinational helpers
  // ------------------------------------------------------------------
  logic        spe, cpol, cpha;
  logic [11:0] half_m1;
  logic        acc, wpush, wcol_set, rpop;
  logic        tick, start_ok, launch, ev_last;
  logic        wfull, wempty, rfull, rempty;
  logic [7:0]  wq;

  always_comb begin
    spe      = spcr[6];
    cpol     = spcr[3];
    cpha     = spcr[2];
    acc      = cyc_i & stb_i & ~ack_o;
    wfull    = (wcnt == 3'd4);
    wempty   = (wcnt == 3'd0);
    rfull    = (rcnt == 3'd4);
    rempty   = (rcnt == 3'd0);
    wq       = wmem[wrp];
    wpush    = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    wcol_set = acc & we_i & (adr_i == 2'd2) & spe & wfull;
    rpop     = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    start_ok = spe & ~wempty;
    tick     = (hcnt == half_m1);
    launch   = start_ok & (~busy | (tick & (ecnt == 5'd16)));
    ev_last  = busy & tick & (ecnt == 5'd15);

    // half period minus one, from rate code {ESPR, SPR}
    unique case ({sper[1:0], spcr[1:0]})
      4'b0000: half_m1 = 12'd0;     // period 2
      4'b0001: half_m1 = 12'd1;     // period 4
      4'b0010: half_m1 = 12'd3;     // period 8
      4'b0011: half_m1 = 12'd15;    // period 32
      4'b0100: half_m1 = 12'd31;    // period 64
      4'b0101: half_m1 = 12'd7;     // period 16
      4'b0110: half_m1 = 12'd63;    // period 128
      4'b0111: half_m1 = 12'd127;   // period 256
      4'b1000: half_m1 = 12'd255;   // period 512
      4'b1001: half_m1 = 12'd511;   // period 1024
      4'b1010: half_m1 = 12'd1023;  // period 2048
      4'b1011: half_m1 = 12'd2047;  // period 4096
      default: half_m1 = 12'd0;
    endcase
  end

  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  // ------------------------------------------------------------------
  // Sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      ack_o   <= 1'b0;
      inta_o  <= 1'b0;
      dat_o   <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      busy    <= 1'b0;
      ecnt    <= 5'd0;
      hcnt    <= 12'd0;
      sck_q   <= 1'b0;
      mosi_q  <= 1'b0;
      txsh    <= 8'h00;
      rxsh    <= 8'h00;
      bcnt    <= 2'd0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      wcnt    <= 3'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
      rcnt    <= 3'd0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spcr[7];

      // ---------------- bus access ----------------
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= dat_i;
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2: dat_o <= rmem[rrp];
            2'd3: dat_o <= sper;
            default: ;
          endcase
        end
      end

      if (!spe) begin
        // ---------------- disabled ----------------
        busy   <= 1'b0;
        ecnt   <= 5'd0;
        hcnt   <= 12'd0;
        sck_q  <= 1'b0;
        mosi_q <= 1'b0;
        bcnt   <= 2'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        wcnt   <= 3'd0;
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        rcnt   <= 3'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
      end else begin
        // ---------------- write FIFO ----------------
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (launch) wrp <= wrp + 2'd1;
        if (wpush && !launch)      wcnt <= wcnt + 3'd1;
        else if (launch && !wpush) wcnt <= wcnt - 3'd1;

        // ---------------- read FIFO ----------------
        if (ev_last) begin
          rmem[rwp] <= {rxsh[6:0], miso_i};
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        if (ev_last && !rpop)      rcnt <= rcnt + 3'd1;
        else if (rpop && !ev_last) rcnt <= rcnt - 3'd1;

        // ---------------- SPIF block counter ----------------
        if (ev_last) begin
          if (bcnt == sper[7:6]) begin
            bcnt <= 2'd0;
            spif <= 1'b1;
          end else begin
            bcnt <= bcnt + 2'd1;
          end
        end

        if (wcol_set) wcol <= 1'b1;

        // ---------------- SPI engine ----------------
        if (!busy) begin
          sck_q <= cpol;
          hcnt  <= 12'd0;
          ecnt  <= 5'd0;
          if (launch) begin
            busy   <= 1'b1;
            txsh   <= wq;
            mosi_q <= wq[7];
          end
        end else if (tick) begin
          hcnt <= 12'd0;
          if (ecnt == 5'd16) begin
            // gap between bytes has elapsed
            if (launch) begin
              txsh   <= wq;
              mosi_q <= wq[7];
              ecnt   <= 5'd0;
            end else begin
              busy <= 1'b0;
            end
          end else begin
            sck_q <= ~sck_q;
            ecnt  <= ecnt + 5'd1;
            if (!ecnt[0]) begin
              // leading edge
              if (cpha) begin
                mosi_q <= txsh[7];
                txsh   <= txsh << 1;
              end
            end else begin
              // trailing edge
              rxsh <= {rxsh[6:0], miso_i};
              if (ecnt != 5'd15 && !cpha) begin
                txsh   <= txsh << 1;
                mosi_q <= txsh[6];
              end
            end
          end
        end else begin
          hcnt <= hcnt + 12'd1;
        end
      end
    end
  end

endmodule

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
  // Helper: half-period count minus one for a rate code {ESPR, SPR}
  // ------------------------------------------------------------------
  function automatic logic [11:0] half_max(input logic [3:0] code);
    case (code)
      4'h0:    half_max = 12'd0;     // period 2
      4'h1:    half_max = 12'd1;     // period 4
      4'h2:    half_max = 12'd3;     // period 8
      4'h3:    half_max = 12'd15;    // period 32
      4'h4:    half_max = 12'd31;    // period 64
      4'h5:    half_max = 12'd7;     // period 16
      4'h6:    half_max = 12'd63;    // period 128
      4'h7:    half_max = 12'd127;   // period 256
      4'h8:    half_max = 12'd255;   // period 512
      4'h9:    half_max = 12'd511;   // period 1024
      4'hA:    half_max = 12'd1023;  // period 2048
      4'hB:    half_max = 12'd2047;  // period 4096
      default: half_max = 12'd0;
    endcase
  endfunction

  // ------------------------------------------------------------------
  // State
  // ------------------------------------------------------------------
  logic [7:0]  spcr_r;      // SPCR storage (bit4 forced to 1 on read)
  logic [7:0]  sper_r;      // SPER storage
  logic        spif, wcol;
  logic [7:0]  wmem [0:3];  // write FIFO
  logic [7:0]  rmem [0:3];  // read FIFO
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  logic        busy;
  logic        sck_q;
  logic [7:0]  sh;          // transmit shift register
  logic [7:0]  rx;          // receive shift register
  logic [3:0]  ecnt;        // edge counter within a byte (0..15)
  logic [11:0] hcnt;        // half-period counter
  logic [1:0]  bcnt;        // transfers counted towards SPIF

  // ------------------------------------------------------------------
  // Combinational decode
  // ------------------------------------------------------------------
  logic        spe, cpha, cpol, spie;
  logic [3:0]  rate;
  logic [11:0] hmax;
  logic [1:0]  icnt;
  logic        acc, wr, rd;
  logic        wfull, wempty, rfull, rempty;
  logic        start, tick;
  logic        wpush, wpop, rpush, rpop;
  logic [7:0]  rx_next;
  logic [7:0]  spcr_v, spsr_v;

  always_comb begin
    spe    = spcr_r[6];
    cpha   = spcr_r[2];
    cpol   = spcr_r[3];
    spie   = spcr_r[7];
    rate   = {sper_r[1:0], spcr_r[1:0]};
    hmax   = half_max(rate);
    icnt   = sper_r[7:6];

    acc    = cyc_i & stb_i & ~ack_o;
    wr     = acc & we_i;
    rd     = acc & ~we_i;

    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);

    start  = spe & ~busy & ~wempty;
    tick   = busy & (hcnt == hmax);
    rx_next = {rx[6:0], miso_i};

    wpush  = wr & (adr_i == 2'd2) & spe & ~wfull;
    wpop   = start;
    rpush  = tick & (ecnt == 4'd15);
    rpop   = rd & (adr_i == 2'd2) & ~rempty;

    spcr_v = {spcr_r[7], spcr_r[6], spcr_r[5], 1'b1, spcr_r[3:0]};
    spsr_v = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    sck_o  = spe & sck_q;
  end

  // ------------------------------------------------------------------
  // Sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_r <= 8'h10;
      sper_r <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      sck_q  <= 1'b0;
      sh     <= 8'd0;
      rx     <= 8'd0;
      ecnt   <= 4'd0;
      hcnt   <= 12'd0;
      bcnt   <= 2'd0;
      mosi_o <= 1'b0;
      ack_o  <= 1'b0;
      dat_o  <= 8'd0;
      inta_o <= 1'b0;
    end else begin
      // ---------------- bus interface ----------------
      ack_o  <= acc;
      inta_o <= spie & spif;

      if (acc) begin
        case (adr_i)
          2'd0: dat_o <= spcr_v;
          2'd1: dat_o <= spsr_v;
          2'd2: dat_o <= rempty ? 8'h00 : rmem[rrp];
          default: dat_o <= sper_r;
        endcase
      end

      if (wr && adr_i == 2'd0)
        spcr_r <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr && adr_i == 2'd3)
        sper_r <= dat_i;

      // ---------------- core ----------------
      if (!spe) begin
        // core disabled: everything cleared, sck idles at CPOL (gated by spe on output)
        busy  <= 1'b0;
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        bcnt  <= 2'd0;
        sck_q <= cpol;
        ecnt  <= 4'd0;
        hcnt  <= 12'd0;
      end else begin
        // SPSR writes clear flags
        if (wr && adr_i == 2'd1 && dat_i[7]) spif <= 1'b0;
        if (wr && adr_i == 2'd1 && dat_i[6]) wcol <= 1'b0;
        if (wr && adr_i == 2'd2 && wfull)    wcol <= 1'b1;

        // write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp       <= wwp + 2'd1;
        end
        if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
        else if (!wpush && wpop) wcnt <= wcnt - 3'd1;

        // read FIFO
        if (rpush) begin
          rmem[rwp] <= rx_next;
          rwp       <= rwp + 2'd1;
        end
        if (rpop)
          rrp <= rrp + 2'd1;
        if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
        else if (!rpush && rpop) rcnt <= rcnt - 3'd1;

        // block counting / interrupt flag
        if (rpush) begin
          if (bcnt == icnt) begin
            bcnt <= 2'd0;
            spif <= 1'b1;
          end else begin
            bcnt <= bcnt + 2'd1;
          end
        end

        // transfer engine
        if (start) begin
          busy   <= 1'b1;
          sh     <= wmem[wrp];
          mosi_o <= wmem[wrp][7];
          wrp    <= wrp + 2'd1;
          hcnt   <= 12'd0;
          ecnt   <= 4'd0;
        end else if (busy) begin
          if (tick) begin
            hcnt  <= 12'd0;
            sck_q <= ~sck_q;
            ecnt  <= ecnt + 4'd1;
            if (!ecnt[0]) begin
              // leading edge
              if (cpha) mosi_o <= sh[7];
            end else begin
              // trailing edge: sample miso, shift out next bit
              rx <= rx_next;
              sh <= {sh[6:0], 1'b0};
              if (!cpha) mosi_o <= sh[6];
              if (ecnt == 4'd15) busy <= 1'b0;
            end
          end else begin
            hcnt <= hcnt + 12'd1;
          end
        end
      end
    end
  end

endmodule

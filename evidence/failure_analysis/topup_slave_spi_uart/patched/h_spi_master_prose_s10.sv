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

  typedef struct packed {
    logic       spie;
    logic       spe;
    logic       rsv;
    logic       mstr;
    logic       cpol;
    logic       cpha;
    logic [1:0] spr;
  } spcr_t;

  typedef struct packed {
    logic [1:0] icnt;
    logic [3:0] rsv;
    logic [1:0] espr;
  } sper_t;

  spcr_t       spcr;
  sper_t       sper;
  logic        spif, wcol;

  logic [7:0]  wmem [4];
  logic [1:0]  wwp, wrp;
  logic [2:0]  wcnt;

  logic [7:0]  rmem [4];
  logic [1:0]  rwp, rrp;
  logic [2:0]  rcnt;

  logic        busy;
  logic        sck_r;
  logic        mosi_r;
  logic [11:0] hcnt;
  logic [11:0] hm1;
  logic [3:0]  ecnt;
  logic [7:0]  txsh;
  logic [7:0]  rxsh;
  logic [1:0]  bcnt;
  logic [7:0]  dat_r;
  logic        ack_r;
  logic        inta_r;

  logic        acc;
  logic        wr_spdr;
  logic        wpush;
  logic        wcol_set;
  logic        rd_spdr;
  logic        rpop;
  logic        wpop;
  logic        rpush;
  logic        tog;
  logic        fin;
  logic [7:0]  rbyte;
  logic [7:0]  rdmux;
  logic        wfull, wempty, rfull, rempty;

  assign ack_o  = ack_r;
  assign inta_o = inta_r;
  assign sck_o  = sck_r;
  assign mosi_o = mosi_r;
  assign dat_o  = dat_r;

  // Half-period minus one, selected by rate code {ESPR, SPR}
  always_comb begin
    case ({sper.espr, spcr.spr})
      4'b0000: hm1 = 12'd0;     // period 2
      4'b0001: hm1 = 12'd1;     // period 4
      4'b0010: hm1 = 12'd3;     // period 8
      4'b0011: hm1 = 12'd15;    // period 32
      4'b0100: hm1 = 12'd31;    // period 64
      4'b0101: hm1 = 12'd7;     // period 16
      4'b0110: hm1 = 12'd63;    // period 128
      4'b0111: hm1 = 12'd127;   // period 256
      4'b1000: hm1 = 12'd255;   // period 512
      4'b1001: hm1 = 12'd511;   // period 1024
      4'b1010: hm1 = 12'd1023;  // period 2048
      4'b1011: hm1 = 12'd2047;  // period 4096
      default: hm1 = 12'd2047;
    endcase
  end

  assign wfull  = (wcnt == 3'd4);
  assign wempty = (wcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);

  assign acc      = cyc_i & stb_i & ~ack_r;
  assign wr_spdr  = acc & we_i & (adr_i == 2'd2) & spcr.spe;
  assign wpush    = wr_spdr & ~wfull;
  assign wcol_set = wr_spdr & wfull;
  assign rd_spdr  = acc & ~we_i & (adr_i == 2'd2);
  assign rpop     = rd_spdr & ~rempty;

  assign tog  = busy & spcr.spe & (hcnt == hm1);
  assign fin  = tog & (ecnt == 4'd15);
  assign rpush = fin;
  assign wpop = spcr.spe & ~wempty & (~busy | fin);
  assign rbyte = {rxsh[6:0], miso_i};

  always_comb begin
    case (adr_i)
      2'd0:    rdmux = spcr;
      2'd1:    rdmux = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rdmux = rmem[rrp];
      default: rdmux = sper;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= spcr_t'(8'h10);
      sper    <= '0;
      ack_r   <= 1'b0;
      inta_r  <= 1'b0;
      dat_r   <= '0;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      wwp     <= '0;
      wrp     <= '0;
      wcnt    <= '0;
      rwp     <= '0;
      rrp     <= '0;
      rcnt    <= '0;
      busy    <= 1'b0;
      sck_r   <= 1'b0;
      mosi_r  <= 1'b0;
      hcnt    <= '0;
      ecnt    <= '0;
      txsh    <= '0;
      rxsh    <= '0;
      bcnt    <= '0;
    end else begin
      ack_r  <= acc;
      inta_r <= spif & spcr.spie;

      if (acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= spcr_t'({dat_i[7:5], 1'b1, dat_i[3:0]});
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd3: sper <= sper_t'(dat_i);
            default: ;
          endcase
        end
        dat_r <= rdmux;
      end

      if (wcol_set) wcol <= 1'b1;

      if (!spcr.spe) begin
        // Core disabled: clear everything
        spif  <= 1'b0;
        wcol  <= 1'b0;
        busy  <= 1'b0;
        sck_r <= 1'b0;
        hcnt  <= '0;
        ecnt  <= '0;
        bcnt  <= '0;
        wwp   <= '0;
        wrp   <= '0;
        wcnt  <= '0;
        rwp   <= '0;
        rrp   <= '0;
        rcnt  <= '0;
      end else begin
        // Write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wpop) wrp <= wrp + 2'd1;
        if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
        else if (wpop && !wpush) wcnt <= wcnt - 3'd1;

        // Read FIFO
        if (rpush) begin
          rmem[rwp] <= rbyte;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
        else if (rpop && !rpush) rcnt <= rcnt - 3'd1;

        // Transfer engine
        if (!busy) begin
          sck_r <= spcr.cpol;
          if (wcnt != 3'd0) begin
            busy   <= 1'b1;
            txsh   <= wmem[wrp];
            mosi_r <= wmem[wrp][7];
            hcnt   <= '0;
            ecnt   <= '0;
          end
        end else if (hcnt == hm1) begin
          hcnt  <= '0;
          sck_r <= ~sck_r;
          ecnt  <= ecnt + 4'd1;
          if (ecnt[0]) rxsh <= {rxsh[6:0], miso_i};
          if (spcr.cpha && ecnt==4'd0) mosi_r <= txsh[7];
          if (spcr.cpha == 1'b0) begin
            if (ecnt[0] && (ecnt != 4'd15)) begin
              txsh   <= txsh << 1;
              mosi_r <= txsh[6];
            end
          end else begin
            if (!ecnt[0] && (ecnt != 4'd0)) begin
              txsh   <= txsh << 1;
              mosi_r <= txsh[6];
            end
          end
          if (fin) begin
            if (bcnt == sper.icnt) begin
              bcnt <= '0;
              spif <= 1'b1;
            end else begin
              bcnt <= bcnt + 2'd1;
            end
            if (wcnt != 3'd0) begin
              txsh   <= wmem[wrp];
              if (!spcr.cpha) mosi_r <= wmem[wrp][7];
              ecnt   <= '0;
            end else begin
              busy <= 1'b0;
            end
          end
        end else begin
          hcnt <= hcnt + 12'd1;
        end
      end
    end
  end

endmodule

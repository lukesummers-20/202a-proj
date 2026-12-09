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

  // Configuration registers
  logic [7:0] spcr, sper;
  logic       spe, cpol, cpha;
  logic [1:0] icnt; logic [3:0] rate;
  logic [11:0] half;

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign icnt = sper[7:6];
  assign rate = {sper[1:0], spcr[1:0]};

  always_comb begin
    case (rate)
      4'b0000: half = 12'd1;
      4'b0001: half = 12'd2;
      4'b0010: half = 12'd4;
      4'b0011: half = 12'd16;
      4'b0100: half = 12'd32;
      4'b0101: half = 12'd8;
      4'b0110: half = 12'd64;
      4'b0111: half = 12'd128;
      4'b1000: half = 12'd256;
      4'b1001: half = 12'd512;
      4'b1010: half = 12'd1024;
      4'b1011: half = 12'd2048;
      default: half = 12'd1;
    endcase
  end

  // FIFOs
  logic [7:0] wmem [0:3];
  logic [1:0] wrp, wwp;
  logic [2:0] wcnt;
  logic [7:0] rmem [0:3];
  logic [1:0] rrp, rwp;
  logic [2:0] rcnt;

  logic wempty, wfull, rempty, rfull;
  assign wempty = (wcnt == 3'd0);
  assign wfull  = wcnt[2];
  assign rempty = (rcnt == 3'd0);
  assign rfull  = rcnt[2];

  // Engine state
  logic        busy;
  logic        spif, wcol;
  logic [3:0]  k;
  logic [11:0] hcnt;
  logic [7:0]  txsh, rxsh;
  logic [1:0]  bcnt;

  // Combinational controls
  logic acc, wr_spdr, wcol_set, push_w, rd_spdr;
  logic start, toggle, last, sample, upd;
  logic [7:0] rx_new;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign wr_spdr  = acc & we_i & (adr_i == 2'd2) & spe;
  assign wcol_set = wr_spdr & wfull;
  assign push_w   = wr_spdr & ~wfull;
  assign rd_spdr  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
  assign start    = spe & ~busy & ~wempty;
  assign toggle   = busy & (hcnt == 12'd0);
  assign last     = toggle & (k == 4'd15);
  assign sample   = toggle & k[0];
  assign upd      = toggle & (cpha ? (~k[0] & (k != 4'd0))
                                   : (k[0] & (k != 4'd15)));
  assign rx_new   = {rxsh[6:0], miso_i};

  // FIFO memories (no reset)
  always_ff @(posedge clk_i) begin
    if (push_w) wmem[wwp] <= dat_i;
    if (last)   rmem[rwp] <= rx_new;
  end

  // Main sequential logic
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      inta_o  <= 1'b0;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      busy    <= 1'b0;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      k       <= 4'd0;
      hcnt    <= 12'd0;
      txsh    <= 8'd0;
      rxsh    <= 8'd0;
      bcnt    <= 2'd0;
      wcnt    <= 3'd0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      rcnt    <= 3'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
    end else begin
      // ---------------- Bus interface ----------------
      ack_o  <= acc;
      inta_o <= spif & spcr[7];

      if (acc & ~we_i) begin
        case (adr_i)
          2'd0: dat_o <= spcr;
          2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
          2'd2: dat_o <= rempty ? 8'h00 : rmem[rrp];
          2'd3: dat_o <= sper;
          default: dat_o <= 8'h00;
        endcase
      end

      if (acc & we_i) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd3: sper <= dat_i;
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          default: ;
        endcase
      end

      // ---------------- FIFO pointers / counts ----------------
      if (!spe) begin
        wcnt <= 3'd0;
        wwp  <= 2'd0;
        wrp  <= 2'd0;
      end else begin
        if (push_w) wwp <= wwp + 2'd1;
        if (start)  wrp <= wrp + 2'd1;
        if (push_w && !start)      wcnt <= wcnt + 3'd1;
        else if (start && !push_w) wcnt <= wcnt - 3'd1;
      end

      if (!spe) begin
        rcnt <= 3'd0;
        rwp  <= 2'd0;
        rrp  <= 2'd0;
      end else begin
        if (last)    rwp <= rwp + 2'd1;
        if (rd_spdr) rrp <= rrp + 2'd1;
        if (last && !rd_spdr)      rcnt <= rcnt + 3'd1;
        else if (rd_spdr && !last) rcnt <= rcnt - 3'd1;
      end

      // ---------------- Flags ----------------
      if (wcol_set) wcol <= 1'b1;
      if (last) begin
        if (bcnt == icnt) begin
          spif <= 1'b1;
          bcnt <= 2'd0;
        end else begin
          bcnt <= bcnt + 2'd1;
        end
      end
      if (!spe) begin
        spif <= 1'b0;
        wcol <= 1'b0;
        bcnt <= 2'd0;
      end

      // ---------------- Transfer engine ----------------
      if (!spe) begin
        busy <= 1'b0;
      end else if (start) begin
        busy <= 1'b1;
        k    <= 4'd0;
        hcnt <= half - 12'd1;
        txsh <= {wmem[wrp][6:0], 1'b0};
        mosi_o <= wmem[wrp][7];
      end else if (busy) begin
        if (hcnt == 12'd0) begin
          k    <= k + 4'd1;
          hcnt <= half - 12'd1;
          if (last) busy <= 1'b0;
        end else begin
          hcnt <= hcnt - 12'd1;
        end
        if (upd) begin
          mosi_o <= txsh[7];
          txsh   <= {txsh[6:0], 1'b0};
        end
      end

      if (sample) rxsh <= rx_new;

      // SCK generation
      if (!spe)       sck_o <= 1'b0;
      else if (!busy) sck_o <= cpol;
      else if (toggle) sck_o <= ~sck_o;
    end
  end

endmodule

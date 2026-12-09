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

  // Control registers
  logic [7:0] spcr;
  logic [7:0] sper;
  logic       spif;
  logic       wcol;
  logic [1:0] tcnt;

  // Bus / decode
  logic acc, wr, rd;
  logic spe, cpol, cpha, spe_nx;

  // FIFOs
  logic [7:0] wmem [0:3];
  logic [7:0] rmem [0:3];
  logic [1:0] wf_wp, wf_rp, rf_wp, rf_rp;
  logic [2:0] wf_cnt, rf_cnt;
  logic wfull, wempty, rfull, rempty;
  logic push, rpop, rpush, start, tick;
  logic [7:0] rx_next;

  // Engine
  logic        busy;
  logic [3:0]  ei;
  logic [7:0]  sh_tx;
  logic [7:0]  rsh;
  logic [11:0] div;
  logic [11:0] half;
  logic [11:0] half_m1;

  assign acc = cyc_i & stb_i & ~ack_o;
  assign wr  = acc & we_i;
  assign rd  = acc & ~we_i;

  assign spe = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign spe_nx = (wr && (adr_i == 2'd0)) ? dat_i[6] : spcr[6];

  assign wfull  = (wf_cnt == 3'd4);
  assign wempty = (wf_cnt == 3'd0);
  assign rfull  = (rf_cnt == 3'd4);
  assign rempty = (rf_cnt == 3'd0);

  assign push  = wr && (adr_i == 2'd2) && spe && !wfull;
  assign start = !busy && spe && !wempty;
  assign tick  = busy && (div == half_m1);
  assign rpush = tick && (ei == 4'd15);
  assign rpop  = rd && (adr_i == 2'd2) && !rempty;
  assign rx_next = {rsh[6:0], miso_i};

  // Rate code {ESPR, SPR} -> half period in clk cycles
  always_comb begin
    case ({sper[1:0], spcr[1:0]})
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

  assign half_m1 = half - 12'd1;

  assign inta_o = spif & spcr[7];

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      tcnt    <= 2'd0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      busy    <= 1'b0;
      ei      <= 4'd0;
      sh_tx   <= 8'h00;
      rsh     <= 8'h00;
      div     <= 12'd0;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      wf_wp   <= 2'd0;
      wf_rp   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_wp   <= 2'd0;
      rf_rp   <= 2'd0;
      rf_cnt  <= 3'd0;
    end else begin
      ack_o <= acc;

      // Register writes
      if (wr && (adr_i == 2'd0)) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr && (adr_i == 2'd3)) sper <= dat_i;
      if (wr && (adr_i == 2'd1)) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end
      if (wr && (adr_i == 2'd2) && spe && wfull) wcol <= 1'b1;

      // Register reads
      if (rd) begin
        case (adr_i)
          2'd0: dat_o <= spcr;
          2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
          2'd2: dat_o <= rmem[rf_rp];
          2'd3: dat_o <= sper;
          default: dat_o <= 8'h00;
        endcase
      end

      // Write FIFO bookkeeping
      if (push) begin
        wmem[wf_wp] <= dat_i;
        wf_wp <= wf_wp + 2'd1;
      end
      if (start) wf_rp <= wf_rp + 2'd1;
      if (push && !start)       wf_cnt <= wf_cnt + 3'd1;
      else if (start && !push)  wf_cnt <= wf_cnt - 3'd1;

      // Read FIFO bookkeeping
      if (rpush) begin
        rmem[rf_wp] <= rx_next;
        rf_wp <= rf_wp + 2'd1;
      end
      if (rpop) rf_rp <= rf_rp + 2'd1;
      if (rpush && !rpop)       rf_cnt <= rf_cnt + 3'd1;
      else if (rpop && !rpush)  rf_cnt <= rf_cnt - 3'd1;

      if (!spe_nx) begin
        // Disabled: abandon transfer, clear FIFOs and flags
        busy   <= 1'b0;
        sck_o  <= 1'b0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        tcnt   <= 2'd0;
        wf_wp  <= 2'd0;
        wf_rp  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_wp  <= 2'd0;
        rf_rp  <= 2'd0;
        rf_cnt <= 3'd0;
        div    <= 12'd0;
      end else begin
        if (!busy) begin
          sck_o <= cpol;
          div   <= 12'd0;
          if (start) begin
            busy   <= 1'b1;
            ei     <= 4'd0;
            sh_tx  <= cpha ? wmem[wf_rp] : (wmem[wf_rp] << 1);
            mosi_o <= wmem[wf_rp][7];
          end
        end else if (tick) begin
          div   <= 12'd0;
          sck_o <= ~sck_o;
          ei    <= ei + 4'd1;
          if (!ei[0]) begin
            // leading edge
            if (cpha) begin
              mosi_o <= sh_tx[7];
              sh_tx  <= sh_tx << 1;
            end
          end else begin
            // trailing edge: sample miso
            rsh <= rx_next;
            if (!cpha) begin
              mosi_o <= sh_tx[7];
              sh_tx  <= sh_tx << 1;
            end
            if (ei == 4'd15) begin
              busy <= 1'b0;
              if (tcnt == sper[7:6]) begin
                tcnt <= 2'd0;
                spif <= 1'b1;
              end else begin
                tcnt <= tcnt + 2'd1;
              end
            end
          end
        end else begin
          div <= div + 12'd1;
        end
      end
    end
  end

endmodule

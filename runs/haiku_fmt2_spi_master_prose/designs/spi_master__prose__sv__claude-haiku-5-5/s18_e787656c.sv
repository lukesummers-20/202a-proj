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
  // Internal state
  // ------------------------------------------------------------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  logic        busy;
  logic [3:0]  ebit;
  logic [11:0] cnt;
  logic [7:0]  tx, rx;
  logic [1:0]  bcnt;

  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic [11:0] half;
  logic        acc, wfull, wempty, rfull, rempty;
  logic        wr_push, rd_pop, start, tick, byte_done;
  logic [7:0]  rx_nx, rd_mux;

  // Half period in clk cycles for a rate code
  function automatic logic [11:0] half_of(input logic [3:0] c);
    case (c)
      4'd0:    half_of = 12'd1;
      4'd1:    half_of = 12'd2;
      4'd2:    half_of = 12'd4;
      4'd3:    half_of = 12'd16;
      4'd4:    half_of = 12'd32;
      4'd5:    half_of = 12'd8;
      4'd6:    half_of = 12'd64;
      4'd7:    half_of = 12'd128;
      4'd8:    half_of = 12'd256;
      4'd9:    half_of = 12'd512;
      4'd10:   half_of = 12'd1024;
      4'd11:   half_of = 12'd2048;
      default: half_of = 12'd1;
    endcase
  endfunction

  // ------------------------------------------------------------------
  // Combinational decode
  // ------------------------------------------------------------------
  always_comb begin
    spe  = spcr[6];
    cpol = spcr[3];
    cpha = spcr[2];
    rate = {sper[1:0], spcr[1:0]};
    half = half_of(rate);

    acc    = cyc_i & stb_i & ~ack_o;
    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);

    wr_push = acc & we_i  & (adr_i == 2'd2) & spe & ~wfull;
    rd_pop  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    start   = spe & ~busy & ~wempty;
    tick    = busy & (cnt == (half - 12'd1));
    byte_done = tick & (ebit == 4'd15);
    rx_nx   = {rx[6:0], miso_i};

    case (adr_i)
      2'd0:    rd_mux = {spcr[7:5], 1'b1, spcr[3:0]};
      2'd1:    rd_mux = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_mux = rmem[rrp];
      2'd3:    rd_mux = sper;
      default: rd_mux = 8'h00;
    endcase
  end

  // ------------------------------------------------------------------
  // Sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack_o  <= 1'b0;
      inta_o <= 1'b0;
      dat_o  <= 8'h00;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      wwp    <= '0;
      wrp    <= '0;
      wcnt   <= '0;
      rwp    <= '0;
      rrp    <= '0;
      rcnt   <= '0;
      busy   <= 1'b0;
      ebit   <= '0;
      cnt    <= '0;
      tx     <= '0;
      rx     <= '0;
      bcnt   <= '0;
    end else begin
      // Bus interface
      ack_o  <= acc;
      inta_o <= spif & spcr[7];
      if (acc && !we_i) dat_o <= rd_mux;

      if (acc && we_i) begin
        case (adr_i)
          2'd0: spcr <= dat_i;
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end
      if (acc && we_i && (adr_i == 2'd2) && spe && wfull)
        wcol <= 1'b1;

      if (!spe) begin
        // Disabled: clear everything
        spif  <= 1'b0;
        wcol  <= 1'b0;
        wwp   <= '0;
        wrp   <= '0;
        wcnt  <= '0;
        rwp   <= '0;
        rrp   <= '0;
        rcnt  <= '0;
        busy  <= 1'b0;
        ebit  <= '0;
        cnt   <= '0;
        bcnt  <= '0;
        sck_o <= 1'b0;
      end else begin
        // Write FIFO
        if (wr_push) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (start) wrp <= wrp + 2'd1;
        if (wr_push && !start)      wcnt <= wcnt + 3'd1;
        else if (!wr_push && start) wcnt <= wcnt - 3'd1;

        // Read FIFO
        if (rd_pop) rrp <= rrp + 2'd1;
        if (byte_done) begin
          rmem[rwp] <= rx_nx;
          rwp <= rwp + 2'd1;
        end
        if (byte_done && !rd_pop)      rcnt <= rcnt + 3'd1;
        else if (!byte_done && rd_pop) rcnt <= rcnt - 3'd1;

        // Transfer engine
        if (!busy) begin
          sck_o <= cpol;
          if (start) begin
            busy <= 1'b1;
            cnt  <= '0;
            ebit <= '0;
            if (cpha) begin
              tx <= wmem[wrp];
            end else begin
              mosi_o <= wmem[wrp][7];
              tx     <= {wmem[wrp][6:0], 1'b0};
            end
          end
        end else if (tick) begin
          cnt   <= '0;
          sck_o <= ~sck_o;
          ebit  <= ebit + 4'd1;
          if (ebit[0]) begin
            // Trailing edge: sample MISO, and update MOSI for CPHA=0
            rx <= rx_nx;
            if (!cpha) begin
              mosi_o <= tx[7];
              tx     <= {tx[6:0], 1'b0};
            end
          end else if (cpha) begin
            // Leading edge: update MOSI for CPHA=1
            mosi_o <= tx[7];
            tx     <= {tx[6:0], 1'b0};
          end
          if (byte_done) begin
            busy <= 1'b0;
            if (bcnt == sper[7:6]) begin
              spif <= 1'b1;
              bcnt <= '0;
            end else begin
              bcnt <= bcnt + 2'd1;
            end
          end
        end else begin
          cnt <= cnt + 12'd1;
        end
      end
    end
  end

endmodule

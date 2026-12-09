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

  // ---------------- registers ----------------
  logic [7:0]  spcr, spier;
  logic        spif, wcol;
  logic [1:0]  tcnt;
  logic        busy;
  logic [10:0] hcnt;
  logic [3:0]  edg;
  logic [7:0]  txsh, rxsh;
  logic        mosi_r, sck_r;
  logic        inta_r, ack_r;
  logic [7:0]  dat_r;
  logic [7:0]  wmem [4];
  logic [7:0]  rmem [4];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;

  // ---------------- derived signals ----------------
  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic [1:0]  icnt;
  logic        wfull, wempty, rfull, rempty;
  logic        acc;
  logic        wpush, wpop, rpush, rpop;
  logic [10:0] hmax;
  logic [7:0]  rdval;
  logic [7:0]  rxnext;
  logic [7:0]  wdata_head, rdata_head;

  function automatic logic [10:0] half_max(input logic [3:0] r);
    case (r)
      4'd0:    half_max = 11'd0;
      4'd1:    half_max = 11'd1;
      4'd2:    half_max = 11'd3;
      4'd3:    half_max = 11'd15;
      4'd4:    half_max = 11'd31;
      4'd5:    half_max = 11'd7;
      4'd6:    half_max = 11'd63;
      4'd7:    half_max = 11'd127;
      4'd8:    half_max = 11'd255;
      4'd9:    half_max = 11'd511;
      4'd10:   half_max = 11'd1023;
      4'd11:   half_max = 11'd2047;
      default: half_max = 11'd0;
    endcase
  endfunction

  always_comb begin
    spe   = spcr[6];
    cpol  = spcr[3];
    cpha  = spcr[2];
    rate  = {spier[1:0], spcr[1:0]};
    icnt  = spier[7:6];
    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);
    acc   = cyc_i & stb_i & ~ack_r;
    hmax  = half_max(rate);
    rxnext = {rxsh[6:0], miso_i};
    wdata_head = wmem[wrp];
    rdata_head = rmem[rrp];

    wpush = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    wpop  = ~busy & spe & ~wempty;
    rpush = busy & (hcnt == hmax) & (edg == 4'd15);
    rpop  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;

    case (adr_i)
      2'd0:    rdval = {spcr[7:5], 1'b1, spcr[3:0]};
      2'd1:    rdval = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rdval = rempty ? 8'h00 : rdata_head_rd(rmem, rrp);
      2'd3:    rdval = spier;
      default: rdval = 8'h00;
    endcase
  end

  // helper to read the read-FIFO head (kept as a function for clarity)
  function automatic logic [7:0] rdata_head_rd(input logic [7:0] m [4], input logic [1:0] p);
    rdata_head_rd = m[p];
  endfunction

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      spier  <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      tcnt   <= 2'd0;
      busy   <= 1'b0;
      hcnt   <= 11'd0;
      edg    <= 4'd0;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      mosi_r <= 1'b0;
      sck_r  <= 1'b0;
      inta_r <= 1'b0;
      ack_r  <= 1'b0;
      dat_r  <= 8'h00;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
    end else begin
      // ---------- bus interface ----------
      ack_r  <= acc;
      inta_r <= spif & spcr[7];
      if (acc) dat_r <= rdval;

      if (acc && we_i) begin
        case (adr_i)
          2'd0: spcr  <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: spier <= dat_i;
          default: ;
        endcase
      end
      if (acc && we_i && (adr_i == 2'd2) && spe && wfull)
        wcol <= 1'b1;

      // ---------- write FIFO ----------
      if (!spe) begin
        wwp  <= 2'd0;
        wrp  <= 2'd0;
        wcnt <= 3'd0;
      end else begin
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wpop) wrp <= wrp + 2'd1;
        wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};
      end

      // ---------- read FIFO ----------
      if (!spe) begin
        rwp  <= 2'd0;
        rrp  <= 2'd0;
        rcnt <= 3'd0;
      end else begin
        if (rpush) begin
          rmem[rwp] <= rxnext;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};
      end

      // ---------- SPI engine ----------
      if (!spe) begin
        busy  <= 1'b0;
        sck_r <= 1'b0;
        hcnt  <= 11'd0;
        edg   <= 4'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        tcnt  <= 2'd0;
      end else if (!busy) begin
        sck_r <= cpol;
        if (!wempty) begin
          busy  <= 1'b1;
          hcnt  <= 11'd0;
          edg   <= 4'd0;
          txsh  <= wdata_head;
          if (!cpha) mosi_r <= wdata_head[7];
        end
      end else if (hcnt == hmax) begin
        hcnt  <= 11'd0;
        sck_r <= ~sck_r;
        edg   <= edg + 4'd1;
        if (!edg[0]) begin
          // leading edge
          if (cpha) mosi_r <= txsh[7];
        end else begin
          // trailing edge
          rxsh <= rxnext;
          txsh <= {txsh[6:0], 1'b0};
          if (!cpha) mosi_r <= txsh[6];
          if (edg == 4'd15) begin
            busy <= 1'b0;
            if (tcnt == icnt) begin
              tcnt <= 2'd0;
              spif <= 1'b1;
            end else begin
              tcnt <= tcnt + 2'd1;
            end
          end
        end
      end else begin
        hcnt <= hcnt + 11'd1;
      end
    end
  end

  // ---------------- outputs ----------------
  assign dat_o  = dat_r;
  assign ack_o  = ack_r;
  assign inta_o = inta_r;
  assign sck_o  = spe & sck_r;
  assign mosi_o = mosi_r;

endmodule

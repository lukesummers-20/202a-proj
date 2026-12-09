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

  // half-period minus one (in clk cycles) from rate code {ESPR, SPR}
  function automatic logic [11:0] half_minus1(input logic [3:0] code);
    case (code)
      4'h0: half_minus1 = 12'd0;
      4'h1: half_minus1 = 12'd1;
      4'h2: half_minus1 = 12'd3;
      4'h3: half_minus1 = 12'd15;
      4'h4: half_minus1 = 12'd31;
      4'h5: half_minus1 = 12'd7;
      4'h6: half_minus1 = 12'd63;
      4'h7: half_minus1 = 12'd127;
      4'h8: half_minus1 = 12'd255;
      4'h9: half_minus1 = 12'd511;
      4'hA: half_minus1 = 12'd1023;
      4'hB: half_minus1 = 12'd2047;
      default: half_minus1 = 12'd0;
    endcase
  endfunction

  // configuration registers
  logic [1:0] spr, espr;
  logic       cpha, cpol, rsv_c, spe, spie;
  logic [3:0] rsv_e;
  logic [1:0] icnt;

  // status
  logic       spif, wcol;
  logic [1:0] blk;

  // FIFOs
  logic [7:0] wq [0:3];
  logic [7:0] rq [0:3];
  logic [1:0] wwr, wrd, rwr, rrd;
  logic [2:0] wcnt, rcnt;

  // engine
  logic        busy;
  logic [3:0]  edge_cnt;
  logic [11:0] div_cnt;
  logic [7:0]  tx_sr, rx_sr;

  logic ack_q_unused;

  // combinational control
  logic        acc, wfull, wempty, rfull, rempty;
  logic        spdr_wr, spdr_rd, spsr_wr, wcol_set;
  logic        wpush, wpop, rpush, rpop;
  logic [11:0] half_m1;
  logic        tick, last_edge, leading, sample;
  logic [7:0]  rx_nxt, done_val, wq_head, rq_head;
  logic [7:0]  status_v;

  always_comb begin
    acc      = cyc_i & stb_i & ~ack_o;
    wfull    = (wcnt == 3'd4);
    wempty   = (wcnt == 3'd0);
    rfull    = (rcnt == 3'd4);
    rempty   = (rcnt == 3'd0);
    half_m1  = half_minus1({espr, spr});
    tick     = busy & (div_cnt == half_m1);
    last_edge = tick & (edge_cnt == 4'd15);
    leading  = ~edge_cnt[0];
    sample   = cpha ? ~leading : leading;
    rx_nxt   = {rx_sr[6:0], miso_i};
    done_val = sample ? rx_nxt : rx_sr;
    wq_head  = wq[wrd];
    rq_head  = rq[rrd];

    spdr_wr  = acc & we_i & (adr_i == 2'd2) & spe;
    spdr_rd  = acc & ~we_i & (adr_i == 2'd2);
    spsr_wr  = acc & we_i & (adr_i == 2'd1);
    wcol_set = spdr_wr & wfull;
    wpush    = spdr_wr & ~wfull;
    wpop     = spe & ~busy & ~wempty;
    rpush    = spe & last_edge;
    rpop     = spdr_rd & ~rempty;

    status_v = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spr <= 2'd0; espr <= 2'd0; cpha <= 1'b0; cpol <= 1'b0;
      rsv_c <= 1'b0; spe <= 1'b0; spie <= 1'b0; rsv_e <= 4'd0; icnt <= 2'd0;
      spif <= 1'b0; wcol <= 1'b0; blk <= 2'd0;
      wwr <= 2'd0; wrd <= 2'd0; rwr <= 2'd0; rrd <= 2'd0;
      wcnt <= 3'd0; rcnt <= 3'd0;
      busy <= 1'b0; edge_cnt <= 4'd0; div_cnt <= 12'd0;
      tx_sr <= 8'd0; rx_sr <= 8'd0;
      sck_o <= 1'b0; mosi_o <= 1'b0;
      ack_o <= 1'b0; inta_o <= 1'b0; dat_o <= 8'd0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spie;

      // bus register access
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: begin
              spr   <= dat_i[1:0];
              cpha  <= dat_i[2];
              cpol  <= dat_i[3];
              rsv_c <= dat_i[5];
              spe   <= dat_i[6];
              spie  <= dat_i[7];
            end
            2'd3: begin
              espr  <= dat_i[1:0];
              rsv_e <= dat_i[5:2];
              icnt  <= dat_i[7:6];
            end
            default: ;
          endcase
        end
        case (adr_i)
          2'd0: dat_o <= {spie, spe, rsv_c, 1'b1, cpol, cpha, spr};
          2'd1: dat_o <= status_v;
          2'd2: dat_o <= rempty ? 8'h00 : rq_head;
          2'd3: dat_o <= {icnt, rsv_e, espr};
          default: dat_o <= 8'h00;
        endcase
      end

      // SPSR write clears flags
      if (spsr_wr) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end

      if (!spe) begin
        // core disabled: reset engine and FIFOs
        busy <= 1'b0;
        sck_o <= 1'b0;
        edge_cnt <= 4'd0;
        div_cnt <= 12'd0;
        wwr <= 2'd0; wrd <= 2'd0; wcnt <= 3'd0;
        rwr <= 2'd0; rrd <= 2'd0; rcnt <= 3'd0;
        spif <= 1'b0;
        wcol <= 1'b0;
        blk <= 2'd0;
      end else begin
        // write FIFO
        if (wpush) begin
          wq[wwr] <= dat_i;
          wwr <= wwr + 2'd1;
        end
        if (wpop) wrd <= wrd + 2'd1;
        if (wpush & ~wpop)      wcnt <= wcnt + 3'd1;
        else if (~wpush & wpop) wcnt <= wcnt - 3'd1;

        // read FIFO
        if (rpush) begin
          rq[rwr] <= done_val;
          rwr <= rwr + 2'd1;
        end
        if (rpop) rrd <= rrd + 2'd1;
        if (rpush & ~rpop)      rcnt <= rcnt + 3'd1;
        else if (~rpush & rpop) rcnt <= rcnt - 3'd1;

        // write collision
        if (wcol_set) wcol <= 1'b1;

        // transfer engine
        if (!busy) begin
          sck_o <= cpol;
          if (wpop) begin
            busy     <= 1'b1;
            edge_cnt <= 4'd0;
            div_cnt  <= 12'd0;
            if (!cpha) begin
              mosi_o <= wq_head[7];
              tx_sr  <= {wq_head[6:0], 1'b0};
            end else begin
              tx_sr  <= wq_head;
            end
          end
        end else begin
          if (tick) begin
            div_cnt  <= 12'd0;
            sck_o    <= ~sck_o;
            edge_cnt <= edge_cnt + 4'd1;
            if (sample) rx_sr <= rx_nxt;
            if (!sample) begin
              mosi_o <= tx_sr[7];
              tx_sr  <= {tx_sr[6:0], 1'b0};
            end
            if (last_edge) begin
              busy <= 1'b0;
              if (blk == icnt) begin
                blk  <= 2'd0;
                spif <= 1'b1;
              end else begin
                blk <= blk + 2'd1;
              end
            end
          end else begin
            div_cnt <= div_cnt + 12'd1;
          end
        end
      end
    end
  end

endmodule

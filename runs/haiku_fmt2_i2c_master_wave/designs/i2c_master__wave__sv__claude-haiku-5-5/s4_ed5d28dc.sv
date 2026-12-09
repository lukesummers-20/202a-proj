module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [1:0] {ST_IDLE, ST_START, ST_BIT, ST_STOP} st_t;

  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, rxsh, sh;
  logic        iflag, tip, al, busy, rxack, cr_ack;
  logic        cmd_wr, cmd_rd, cmd_sto, hold;
  st_t         st;
  logic [1:0]  q;
  logic [3:0]  bcnt;
  logic [15:0] cnt;
  logic        scl_pd, sda_pd;
  logic        qend, bus_start, bus_stop, lost_bus, lost_arb, chk;

  always_comb begin
    bus_start = scl_pd & scl_i & sda_pd & ~sda_i;
    bus_stop  = scl_pd & scl_i & ~sda_pd & sda_i;
    qend      = (cnt == prer) && ((q != 2'd1) || scl_i);
    chk       = (cmd_wr && (bcnt != 4'd8)) || (cmd_rd && (bcnt == 4'd8) && cr_ack);
    lost_bus  = (st == ST_BIT) && bus_stop;
    lost_arb  = (st == ST_BIT) && (q == 2'd2) && qend && chk && sda_o && ~sda_i;
    inta_o    = iflag & ien;
  end

  always_ff @(posedge clk) begin
    scl_pd <= scl_i;
    sda_pd <= sda_i;
    if (rst) begin
      prer   <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      rxsh   <= 8'h00;
      sh     <= 8'h00;
      iflag  <= 1'b0;
      tip    <= 1'b0;
      al     <= 1'b0;
      busy   <= 1'b0;
      rxack  <= 1'b0;
      cr_ack <= 1'b0;
      cmd_wr <= 1'b0;
      cmd_rd <= 1'b0;
      cmd_sto<= 1'b0;
      hold   <= 1'b0;
      st     <= ST_IDLE;
      q      <= 2'd0;
      bcnt   <= 4'd0;
      cnt    <= 16'd0;
      scl_o  <= 1'b1;
      sda_o  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      ack_o <= 1'b0;

      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // register bus access
      if (cyc_i && stb_i && !ack_o) begin
        ack_o <= 1'b1;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: begin
              if (dat_i[0]) iflag <= 1'b0;
              if (en && !tip && (dat_i[4] || dat_i[5] || dat_i[6])) begin
                tip     <= 1'b1;
                cr_ack  <= dat_i[3];
                cmd_wr  <= dat_i[4];
                cmd_rd  <= dat_i[5];
                cmd_sto <= dat_i[6];
                sh      <= txr;
                bcnt    <= 4'd0;
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[7] || !hold) begin
                  st  <= ST_START;
                  q   <= hold ? 2'd0 : 2'd1;
                  sda_o <= 1'b1;
                end else if (dat_i[4] || dat_i[5]) begin
                  st  <= ST_BIT;
                  q   <= 2'd0;
                  sda_o <= dat_i[4] ? txr[7] : 1'b1;
                end else begin
                  st  <= ST_STOP;
                  q   <= 2'd0;
                  sda_o <= 1'b0;
                end
              end
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= {en, ien, 6'b000000};
            3'd3: dat_o <= rxr;
            3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // bit-level command engine
      if (tip) begin
        if (lost_bus || lost_arb) begin
          tip   <= 1'b0;
          al    <= 1'b1;
          iflag <= 1'b1;
          hold  <= 1'b0;
          st    <= ST_IDLE;
          scl_o <= 1'b1;
          sda_o <= 1'b1;
          q     <= 2'd0;
        end else if (qend) begin
          case (st)
            ST_START: begin
              case (q)
                2'd0: begin
                  scl_o <= 1'b1;
                  q     <= 2'd1;
                end
                2'd1: begin
                  sda_o <= 1'b0;
                  q     <= 2'd2;
                end
                2'd2: begin
                  scl_o <= 1'b0;
                  q     <= 2'd3;
                end
                default: begin
                  if (cmd_wr || cmd_rd) begin
                    st    <= ST_BIT;
                    q     <= 2'd0;
                    bcnt  <= 4'd0;
                    sda_o <= cmd_wr ? sh[7] : 1'b1;
                  end else if (cmd_sto) begin
                    st    <= ST_STOP;
                    q     <= 2'd0;
                    sda_o <= 1'b0;
                  end else begin
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                    hold  <= 1'b1;
                    st    <= ST_IDLE;
                  end
                end
              endcase
            end

            ST_BIT: begin
              case (q)
                2'd0: begin
                  scl_o <= 1'b1;
                  q     <= 2'd1;
                end
                2'd1: begin
                  q <= 2'd2;
                end
                2'd2: begin
                  scl_o <= 1'b0;
                  q     <= 2'd3;
                  if (bcnt == 4'd8) begin
                    if (cmd_wr) rxack <= sda_i;
                    if (cmd_rd) rxr   <= rxsh;
                  end else if (cmd_rd) begin
                    rxsh <= {rxsh[6:0], sda_i};
                  end
                end
                default: begin
                  if (bcnt == 4'd8) begin
                    if (cmd_sto) begin
                      st    <= ST_STOP;
                      q     <= 2'd0;
                      sda_o <= 1'b0;
                    end else begin
                      tip   <= 1'b0;
                      iflag <= 1'b1;
                      hold  <= 1'b1;
                      st    <= ST_IDLE;
                    end
                  end else begin
                    bcnt <= bcnt + 4'd1;
                    sh   <= {sh[6:0], 1'b0};
                    q    <= 2'd0;
                    if (bcnt == 4'd7)
                      sda_o <= cmd_wr ? 1'b1 : cmd_ack_bit(cr_ack);
                    else
                      sda_o <= cmd_wr ? sh[6] : 1'b1;
                  end
                end
              endcase
            end

            ST_STOP: begin
              case (q)
                2'd0: begin
                  scl_o <= 1'b1;
                  q     <= 2'd1;
                end
                2'd1: begin
                  sda_o <= 1'b1;
                  q     <= 2'd2;
                end
                default: begin
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                  hold  <= 1'b0;
                  st    <= ST_IDLE;
                end
              endcase
            end

            default: ;
          endcase
        end

        if (qend)
          cnt <= 16'd0;
        else if ((q != 2'd1) || scl_i)
          cnt <= cnt + 16'd1;
      end else begin
        cnt <= 16'd0;
      end
    end
  end

  // helper: value of the ninth-pulse data line for a read acknowledge
  function automatic logic cmd_ack_bit(input logic a);
    cmd_ack_bit = a;
  endfunction

endmodule

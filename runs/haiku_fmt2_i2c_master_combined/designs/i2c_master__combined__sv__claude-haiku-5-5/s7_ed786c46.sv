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

  typedef enum logic [3:0] {
    S_IDLE    = 4'd0,
    S_REP_LO  = 4'd1,
    S_STA_HI  = 4'd2,
    S_STA_SDA = 4'd3,
    S_STA_LO  = 4'd4,
    S_BIT_LO  = 4'd5,
    S_BIT_HI  = 4'd6,
    S_STO_LO  = 4'd7,
    S_STO_HI  = 4'd8
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  sh;
  logic [7:0]  rsh;
  logic [3:0]  bitcnt;
  logic [16:0] tmr;
  logic        sclr;
  logic        sdar;
  logic        held;
  logic        tip;
  logic        busy;
  logic        al;
  logic        ifr;
  logic        rxack;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        sda_d;
  logic        access;
  logic [7:0]  rdval;
  logic        tdone;
  logic        cnt_en;
  logic        hi_state;
  logic        phase_done;
  logic        chk;
  logic        bitval;
  logic        start_seen;
  logic        stop_seen;
  logic        foreign_stop;

  assign access      = cyc_i & stb_i & ~ack_o;
  assign scl_o       = sclr;
  assign sda_o       = sdar;
  assign inta_o      = ifr & ctr[6];

  // read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rdval = prer[7:0];
      3'd1:    rdval = prer[15:8];
      3'd2:    rdval = ctr;
      3'd3:    rdval = rxr;
      3'd4:    rdval = {rxack, busy, al, 3'b000, tip, ifr};
      default: rdval = 8'h00;
    endcase
  end

  // phase timing: every phase lasts 2P clk cycles; high phases only count while scl_i is high
  assign hi_state    = (st == S_STA_HI) || (st == S_STA_SDA) || (st == S_BIT_HI) || (st == S_STO_HI);
  assign cnt_en      = !hi_state || scl_i;
  assign tdone       = (tmr == {prer, 1'b1});
  assign phase_done  = tdone && cnt_en && (st != S_IDLE);

  // arbitration check: core is sending a 1 and sda_i is low during high phase
  assign chk    = c_wr ? ((bitcnt != 4'd8) && sdar) : (c_rd && (bitcnt == 4'd8) && sdar);

  // value driven on sda during low phase of a bit
  assign bitval = c_wr ? ((bitcnt == 4'd8) ? 1'b1 : sh[7])
                       : ((bitcnt == 4'd8) ? c_ack : 1'b1);

  // bus condition detection
  assign start_seen   = scl_i & ~sda_i & sda_d;
  assign stop_seen    = scl_i & sda_i & ~sda_d;
  assign foreign_stop = stop_seen && (st != S_IDLE) && (st != S_STO_LO) && (st != S_STO_HI);

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      rsh      <= 8'h00;
      bitcnt   <= 4'd0;
      tmr      <= '0;
      sclr     <= 1'b1;
      sdar     <= 1'b1;
      st       <= S_IDLE;
      held     <= 1'b0;
      tip      <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      ifr      <= 1'b0;
      rxack    <= 1'b0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      sda_d    <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      sda_d <= sda_i;
      ack_o <= access;
      if (access) dat_o <= rdval;

      // ---------------- register bus writes ----------------
      if (access && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b0};
          3'd3: txr        <= dat_i;
          3'd4: begin
            if (dat_i[0]) ifr <= 1'b0;   // IACK
            if ((dat_i[6] | dat_i[5] | dat_i[4]) && ctr[7] && (st == S_IDLE)) begin
              c_sta <= dat_i[7];
              c_sto <= dat_i[6];
              c_rd  <= dat_i[5];
              c_wr  <= dat_i[4];
              c_ack <= dat_i[3];
              tip   <= dat_i[5] | dat_i[4];
              sh    <= txr;
              bitcnt <= 4'd0;
              if (dat_i[7]) begin
                al   <= 1'b0;
                held <= 1'b1;
                sdar <= 1'b1;
                st   <= held ? S_REP_LO : S_STA_HI;
              end else if (dat_i[5] | dat_i[4]) begin
                st   <= S_BIT_LO;
              end else begin
                sdar <= 1'b0;
                st   <= S_STO_LO;
              end
            end
          end
          default: ;
        endcase
      end

      // ---------------- bit engine ----------------
      if (st == S_IDLE || phase_done) begin
        tmr <= '0;
      end else if (cnt_en) begin
        tmr <= tmr + 17'd1;
      end

      case (st)
        S_IDLE: ;

        S_REP_LO: begin
          if (phase_done) begin
            sclr <= 1'b1;
            st   <= S_STA_HI;
          end
        end

        S_STA_HI: begin
          if (phase_done) begin
            sdar <= 1'b0;
            st   <= S_STA_SDA;
          end
        end

        S_STA_SDA: begin
          if (phase_done) begin
            sclr <= 1'b0;
            st   <= S_STA_LO;
          end
        end

        S_STA_LO: begin
          if (phase_done) begin
            if (c_rd || c_wr) begin
              st <= S_BIT_LO;
            end else if (c_sto) begin
              st <= S_STO_LO;
            end else begin
              st  <= S_IDLE;
              tip <= 1'b0;
              ifr <= 1'b1;
            end
          end
        end

        S_BIT_LO: begin
          sdar <= bitval;
          if (phase_done) begin
            sclr <= 1'b1;
            st   <= S_BIT_HI;
          end
        end

        S_BIT_HI: begin
          if (phase_done) begin
            if (chk && !sda_i) begin
              // arbitration lost
              al   <= 1'b1;
              ifr  <= 1'b1;
              tip  <= 1'b0;
              held <= 1'b0;
              sclr <= 1'b1;
              sdar <= 1'b1;
              st   <= S_IDLE;
            end else begin
              if (c_rd && (bitcnt != 4'd8)) rsh <= {rsh[6:0], sda_i};
              if (c_wr && (bitcnt == 4'd8)) rxack <= sda_i;
              if (bitcnt == 4'd8) begin
                if (c_rd) rxr <= rsh;
                if (c_sto) begin
                  sclr <= 1'b0;
                  sdar <= 1'b0;
                  st   <= S_STO_LO;
                end else begin
                  sclr <= 1'b0;
                  tip  <= 1'b0;
                  ifr  <= 1'b1;
                  st   <= S_IDLE;
                end
              end else begin
                bitcnt <= bitcnt + 4'd1;
                sh     <= {sh[6:0], 1'b0};
                sclr   <= 1'b0;
                st     <= S_BIT_LO;
              end
            end
          end
        end

        S_STO_LO: begin
          sdar <= 1'b0;
          if (phase_done) begin
            sclr <= 1'b1;
            st   <= S_STO_HI;
          end
        end

        S_STO_HI: begin
          sclr <= 1'b1;
          sdar <= 1'b0;
          if (phase_done) begin
            sdar <= 1'b1;
            tip  <= 1'b0;
            ifr  <= 1'b1;
            held <= 1'b0;
            st   <= S_IDLE;
          end
        end

        default: st <= S_IDLE;
      endcase

      // ---------------- foreign STOP: arbitration lost ----------------
      if (foreign_stop) begin
        al   <= 1'b1;
        ifr  <= 1'b1;
        tip  <= 1'b0;
        held <= 1'b0;
        sclr <= 1'b1;
        sdar <= 1'b1;
        st   <= S_IDLE;
      end

      // ---------------- bus BUSY tracking ----------------
      if (start_seen)
        busy <= 1'b1;
      else if (stop_seen)
        busy <= 1'b0;
    end
  end

endmodule

module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_IDLE,
        S_ADDR,
        S_ADDR_ACK,
        S_WR,
        S_WR_ACK,
        S_RD,
        S_RD_ACK
    } state_t;

    state_t state;

    // Synchronizers and glitch filters (a level must persist 5 clk cycles)
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [4:0] sh_scl, sh_sda;
    logic scl_f, sda_f;
    logic scl_p, sda_p;

    // Edge events
    logic ev_start, ev_stop, ev_rise, ev_fall;

    // FSM data
    logic [3:0] cnt;
    logic [7:0] rxbyte;
    logic [7:0] txbyte;
    logic [7:0] ptr;
    logic       got_ptr;
    logic [7:0] r0, r1, r2, r3;

    logic       addr_match;
    logic [7:0] wr_byte;
    logic [7:0] rd_now;

    always_comb begin
        ev_start = sda_p & ~sda_f & scl_f;
        ev_stop  = ~sda_p & sda_f & scl_f;
        ev_rise  = scl_f & ~scl_p;
        ev_fall  = ~scl_f & scl_p;
    end

    always_comb begin
        addr_match = (rxbyte[7:1] == 7'h3C);
        wr_byte    = {rxbyte[6:0], sda_f};
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_now = r0;
            8'd1:    rd_now = r1;
            8'd2:    rd_now = r2;
            8'd3:    rd_now = r3;
            8'd4:    rd_now = reg4_i;
            8'd5:    rd_now = reg5_i;
            8'd6:    rd_now = reg6_i;
            8'd7:    rd_now = reg7_i;
            default: rd_now = 8'h00;
        endcase
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    // Synchronization and glitch filtering
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1;
            scl_s2 <= 1'b1;
            sda_s1 <= 1'b1;
            sda_s2 <= 1'b1;
            sh_scl <= 5'h1f;
            sh_sda <= 5'h1f;
            scl_f  <= 1'b1;
            sda_f  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            sh_scl <= {sh_scl[3:0], scl_s2};
            sh_sda <= {sh_sda[3:0], sda_s2};
            if (sh_scl == 5'h1f)      scl_f <= 1'b1;
            else if (sh_scl == 5'h00) scl_f <= 1'b0;
            if (sh_sda == 5'h1f)      sda_f <= 1'b1;
            else if (sh_sda == 5'h00) sda_f <= 1'b0;
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            cnt     <= 4'd0;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            got_ptr <= 1'b0;
            rxbyte  <= 8'd0;
            txbyte  <= 8'd0;
            r0      <= 8'd0;
            r1      <= 8'd0;
            r2      <= 8'd0;
            r3      <= 8'd0;
        end else if (ev_start) begin
            state <= S_ADDR;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else if (ev_stop) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore bus until next START
                end

                S_ADDR: begin
                    if (ev_rise) begin
                        rxbyte <= {rxbyte[6:0], sda_f};
                        if (cnt == 4'd7) begin
                            state <= S_ADDR_ACK;
                            cnt   <= 4'd0;
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                end

                S_ADDR_ACK: begin
                    if (ev_fall) begin
                        if (cnt == 4'd0) begin
                            if (addr_match) begin
                                sda_o <= 1'b0;
                                cnt   <= 4'd1;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            if (rxbyte[0]) begin
                                state  <= S_RD;
                                txbyte <= rd_now;
                                sda_o  <= rd_now[7];
                            end else begin
                                state   <= S_WR;
                                got_ptr <= 1'b0;
                            end
                        end
                    end
                end

                S_WR: begin
                    if (ev_rise) begin
                        if (cnt == 4'd7) begin
                            state <= S_WR_ACK;
                            cnt   <= 4'd0;
                            if (!got_ptr) begin
                                ptr     <= wr_byte;
                                got_ptr <= 1'b1;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: r0 <= wr_byte;
                                    8'd1: r1 <= wr_byte;
                                    8'd2: r2 <= wr_byte;
                                    8'd3: r3 <= wr_byte;
                                    default: ;
                                endcase
                            end
                        end else begin
                            rxbyte <= {rxbyte[6:0], sda_f};
                            cnt    <= cnt + 4'd1;
                        end
                    end
                end

                S_WR_ACK: begin
                    if (ev_fall) begin
                        if (cnt == 4'd0) begin
                            sda_o <= 1'b0;
                            cnt   <= 4'd1;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WR;
                        end
                    end
                end

                S_RD: begin
                    if (ev_rise) begin
                        cnt <= cnt + 4'd1;
                    end else if (ev_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            state <= S_RD_ACK;
                            cnt   <= 4'd0;
                        end else begin
                            sda_o <= txbyte[~cnt[2:0]];
                        end
                    end
                end

                S_RD_ACK: begin
                    if (ev_rise) begin
                        if (sda_f == 1'b0) begin
                            state  <= S_RD;
                            cnt    <= 4'd0;
                            txbyte <= rd_now;
                        end else begin
                            state <= S_IDLE;
                            sda_o <= 1'b1;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

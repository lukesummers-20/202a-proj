module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic [1:0] sync;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            sync <= 2'b11;
            cnt  <= '0;
            dout <= 1'b1;
        end else begin
            sync <= {sync[0], din};
            if (sync[1] == dout) begin
                cnt <= '0;
            end else if (cnt == 3'd5) begin
                dout <= sync[1];
                cnt  <= '0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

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
    localparam logic [6:0] DEV_ADDR = 7'h3C;

    typedef enum logic [2:0] {
        S_IDLE,
        S_RX,
        S_RX_ACK,
        S_TX,
        S_TX_ACK
    } state_t;

    logic scl_f, sda_f, scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & sda_p & ~sda_f;
        stop_c   = scl_f & scl_p & ~sda_p & sda_f;
    end

    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic       is_addr;
    logic       got_ptr;
    logic       rw;
    logic       m_ack;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0: rd_data = reg0_o;
            8'd1: rd_data = reg1_o;
            8'd2: rd_data = reg2_o;
            8'd3: rd_data = reg3_o;
            8'd4: rd_data = reg4_i;
            8'd5: rd_data = reg5_i;
            8'd6: rd_data = reg6_i;
            8'd7: rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            bitcnt  <= '0;
            shreg   <= '0;
            is_addr <= 1'b0;
            got_ptr <= 1'b0;
            rw      <= 1'b0;
            m_ack   <= 1'b0;
            ptr     <= '0;
            reg0_o  <= '0;
            reg1_o  <= '0;
            reg2_o  <= '0;
            reg3_o  <= '0;
        end else if (start_c) begin
            state   <= S_RX;
            bitcnt  <= '0;
            is_addr <= 1'b1;
            sda_o   <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: sda_o <= 1'b1;

                S_RX: begin
                    if (scl_rise && bitcnt < 4'd8) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        if (is_addr) begin
                            is_addr <= 1'b0;
                            if (shreg[7:1] == DEV_ADDR) begin
                                rw      <= shreg[0];
                                got_ptr <= 1'b0;
                                sda_o   <= 1'b0;
                                state   <= S_RX_ACK;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            if (!got_ptr) begin
                                ptr     <= shreg;
                                got_ptr <= 1'b1;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                            sda_o <= 1'b0;
                            state <= S_RX_ACK;
                        end
                    end
                end

                S_RX_ACK: begin
                    if (scl_fall) begin
                        bitcnt <= '0;
                        if (rw) begin
                            shreg <= rd_data;
                            sda_o <= rd_data[7];
                            ptr   <= ptr + 8'd1;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_TX_ACK;
                        end else begin
                            shreg <= {shreg[6:0], 1'b0};
                            sda_o <= shreg[6];
                        end
                    end
                end

                S_TX_ACK: begin
                    if (scl_rise) begin
                        m_ack <= ~sda_f;
                    end else if (scl_fall) begin
                        if (m_ack) begin
                            bitcnt <= '0;
                            shreg  <= rd_data;
                            sda_o  <= rd_data[7];
                            ptr    <= ptr + 8'd1;
                            state  <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end
endmodule
